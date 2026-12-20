## Command line tool for translators and build scripts: `makepot` collects the
## strings of a source directory, `merge` updates a `.po` file with them, `compile` turns
## it into a `.mo` file.
import std/[os, strutils, tables]
import gettext_i18n/[po, extract]

const Usage = """
i18n_tool makepot <source dir> <out.pot> [--domain=name]
i18n_tool merge <lang.po> <new.pot>
i18n_tool compile <in.po> [out.mo]"""

proc main(): int =
  ## Runs the command line and returns the exit code: 0 on success, 1 on
  ## errors and 2 on wrong usage.
  var arguments: seq[string]
  var domain = "default"
  # The option may stand anywhere between the other arguments.
  for parameter in commandLineParams():
    if parameter.startsWith("--domain="): domain = parameter["--domain=".len .. ^1]
    else: arguments.add parameter

  # makepot <source dir> <out.pot>
  if arguments.len == 3 and arguments[0] == "makepot":
    if not dirExists(arguments[1]):
      stderr.writeLine "not a directory: " & arguments[1]
      return 1
    var extractor = Extractor(domain: domain)
    extractor.extractDir(arguments[1])
    # Warnings go to stderr and do not change the exit code.
    for warning in extractor.warnings: stderr.writeLine "warning: " & warning
    writeFile(arguments[2], extractor.toPot)
    echo $extractor.entries.len & " strings -> " & arguments[2]
  # merge <lang.po> <new.pot>
  elif arguments.len == 3 and arguments[0] == "merge":
    mergePoFile(arguments[1], arguments[2])
    echo "-> " & arguments[1]
  # compile <in.po> [out.mo], by default next to the source
  elif arguments.len in 2 .. 3 and arguments[0] == "compile":
    let targetPath = if arguments.len == 3: arguments[2] else: arguments[1].changeFileExt("mo")
    compilePoFile(arguments[1], targetPath)
    # The file is usable anyway, so these are only warnings.
    for warning in placeholderWarnings(readFile(arguments[1])):
      stderr.writeLine "warning: " & warning
    echo "-> " & targetPath
  else:
    # Unknown command or wrong number of arguments.
    echo Usage
    return 2

try:
  # Expected errors end with a short message instead of a stack trace.
  quit main()
except IOError, OSError, PoError:
  stderr.writeLine getCurrentExceptionMsg()
  quit 1
