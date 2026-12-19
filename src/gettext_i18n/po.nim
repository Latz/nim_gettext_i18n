## `.po` / `.pot` parsing, writing and compiling.
##
## An entry looks like this; everything except `msgid` and `msgstr` is optional:
##
## .. code-block::
##   # translator comment
##   #. comment from the source
##   #: file.nim:12
##   #, fuzzy
##   msgctxt "context"
##   msgid "singular"
##   msgid_plural "plural"
##   msgstr[0] "first form"
##   msgstr[1] "second form"
import std/[strutils, sequtils, sets, os, tables]
from std/unicode import runeLen, runeSubStr
import ./[mo, plural]

type
  PoEntry* = object
    ## One message with its translations and comments.
    comments*: seq[string]            ## `# ` translator comments
    extractedComments*: seq[string]   ## `#.` comments from the source
    references*: seq[string]          ## `#:`
    flags*: seq[string]               ## `#,`
    hasContext*: bool   ## tells an empty context from a missing one
    context*, singular*, plural*: string
    translations*: seq[string]        ## one item, or one per plural form

  PoError* = object of ValueError
    ## Raised for invalid `.po` source.

proc unquote(quotedText: string, lineNumber: int): string =
  ## Returns the content of a quoted string with its escapes resolved.
  ## Unknown escapes are kept as they are.
  template fail(message: string) =
    ## Aborts with a `PoError` that names the line.
    raise newException(PoError, "line " & $lineNumber & ": " & message)
  # Both quotes must be there; the rest of the line must be empty.
  let quotedText = quotedText.strip
  if quotedText.len < 2 or quotedText[0] != '"' or quotedText[^1] != '"':
    fail "expected a quoted string"
  # Start behind the opening quote and stop before the closing one.
  var position = 1
  while position < quotedText.len - 1:
    # A quote inside the text would have to be escaped.
    if quotedText[position] == '"': fail "unescaped quote"
    # Ordinary characters are copied.
    if quotedText[position] != '\\':
      result.add quotedText[position]
      inc position
      continue
    inc position
    if position >= quotedText.len - 1: fail "unterminated string"
    # A backslash: the next character decides what it stands for.
    case quotedText[position]
    of 'n': result.add '\n'
    of 't': result.add '\t'
    of 'r': result.add '\r'
    of '"': result.add '"'
    of '\\': result.add '\\'
    else: result.add "\\" & quotedText[position]
    inc position

proc parsePo*(text: string): seq[PoEntry] =
  ## Parses `.po` or `.pot` source; the header is the entry without `singular`.
  ## Raises `PoError` on syntax errors and on duplicate or incomplete entries.
  var
    # the entry that is being read
    entry: PoEntry
    # whether its `msgid` has been seen
    hasSingular = false
    continuationTarget: ptr string = nil   # where continuation lines go
    # current line and line of the last `msgid`, for error messages
    lineNumber, singularLine = 0
    # context and singular together identify an entry
    seenKeys: HashSet[(bool, string, string)]

  template fail(errorLine: int, message: string) =
    ## Aborts with a `PoError` that names the line.
    raise newException(PoError, "line " & $errorLine & ": " & message)

  template flush() =
    ## Checks the current entry, adds it to the result and starts a new one.
    if hasSingular:
      # The entry must be complete and must not exist already.
      if entry.translations.len == 0: fail singularLine, "msgid without msgstr"
      if seenKeys.containsOrIncl((entry.hasContext, entry.context, entry.singular)):
        fail singularLine, "duplicate msgid"
      # Store it and begin with an empty one.
      result.add entry
      entry = PoEntry()
      hasSingular = false
    # A string without keyword would have nothing to continue now.
    continuationTarget = nil

  var source = text
  # Some Windows editors put a byte order mark at the beginning.
  source.removePrefix("\xEF\xBB\xBF")
  for rawLine in source.splitLines:
    inc lineNumber
    let line = rawLine.strip
    if line.len == 0:
      # A blank line ends an entry only if it is complete.
      if entry.translations.len > 0: flush()
    elif line.startsWith("#"):
      # Comments belong to the entry that follows them.
      if entry.translations.len > 0: flush()
      continuationTarget = nil
      # `#~` marks entries whose text no longer exists in the source.
      if line.startsWith("#~"):
        if not hasSingular: entry = PoEntry()   # its flags and comments are obsolete too
      # `#|` holds the previous msgid of a fuzzy entry, which is not needed.
      elif line.startsWith("#|"): discard
      # The second character tells the kind of comment.
      elif line.startsWith("#."): entry.extractedComments.add line[2 .. ^1].strip
      elif line.startsWith("#:"): entry.references.add line[2 .. ^1].splitWhitespace
      elif line.startsWith("#,"):
        entry.flags.add line[2 .. ^1].split(',').mapIt(it.strip)
      else: entry.comments.add line[1 .. ^1].strip
    elif line.startsWith("\""):
      if continuationTarget == nil: fail lineNumber, "unexpected string"
      # A line with only a string continues the value above it.
      continuationTarget[].add unquote(line, lineNumber)
    else:
      # All other lines consist of a keyword and a string.
      let lineParts = line.split(maxsplit = 1)
      if lineParts.len != 2: fail lineNumber, "incomplete line"
      let keyword = lineParts[0]
      let value = unquote(lineParts[1], lineNumber)
      # These start a new entry, even without a blank line before them.
      if keyword in ["msgctxt", "msgid"] and hasSingular: flush()
      # Store the value and remember where following lines have to be appended.
      if keyword == "msgctxt":
        entry.hasContext = true
        entry.context = value
        continuationTarget = addr entry.context
      elif keyword == "msgid":
        hasSingular = true
        singularLine = lineNumber
        entry.singular = value
        continuationTarget = addr entry.singular
      elif keyword == "msgid_plural":
        entry.plural = value
        continuationTarget = addr entry.plural
      elif keyword == "msgstr" or keyword.startsWith("msgstr["):
        # A translation needs a text that it belongs to, and without plural there is
        # exactly one.
        if not hasSingular: fail lineNumber, "msgstr without msgid"
        if entry.plural.len == 0 and entry.translations.len > 0: fail lineNumber, "second msgstr"
        # The forms must be numbered 0, 1, 2, ... because their position in the list
        # is the index that the plural rule returns.
        let expectedKeyword =
          if entry.plural.len > 0: "msgstr[" & $entry.translations.len & "]" else: "msgstr"
        if keyword != expectedKeyword:
          fail lineNumber, "expected " & expectedKeyword & ", got " & keyword
        entry.translations.add value
        continuationTarget = addr entry.translations[^1]
      else:
        fail lineNumber, "unknown keyword " & keyword
  # The last entry has no blank line or comment behind it that would end it.
  flush()

proc quoted(text: string): string =
  ## Returns `text` as a quoted `.po` string; the reverse of `unquote`.
  # `multiReplace` scans only once, so a replacement is never replaced again.
  "\"" & text.multiReplace(("\\", "\\\\"), ("\"", "\\\""), ("\n", "\\n"),
                           ("\t", "\\t"), ("\r", "\\r")) & "\""

proc field(keyword, value: string): string =
  ## Multi-line values are split after each newline, as gettext does.
  let firstNewline = value.find('\n')
  # A text of one line stays next to the keyword.
  if firstNewline < 0 or firstNewline == value.high:
    return keyword & " " & quoted(value) & "\n"
  # Start with an empty string, then write one line per line of text.
  result = keyword & " \"\"\n"
  var segmentStart = 0
  while segmentStart < value.len:
    var segmentEnd = value.find('\n', segmentStart)
    # The last line may come without a newline.
    if segmentEnd < 0: segmentEnd = value.high
    result.add quoted(value[segmentStart .. segmentEnd]) & "\n"
    segmentStart = segmentEnd + 1

proc writePo*(entries: openArray[PoEntry]): string =
  ## Returns `.po` source for `entries`; missing translations stay empty.
  for entryIndex, entry in entries:
    # A blank line between the entries.
    if entryIndex > 0: result.add "\n"
    # First the comments, in the order that gettext uses.
    for comment in entry.comments: result.add "# " & comment & "\n"
    for comment in entry.extractedComments: result.add "#. " & comment & "\n"
    for reference in entry.references: result.add "#: " & reference & "\n"
    if entry.flags.len > 0: result.add "#, " & entry.flags.join(", ") & "\n"
    # Then context, text and translations.
    if entry.hasContext: result.add field("msgctxt", entry.context)
    result.add field("msgid", entry.singular)
    if entry.plural.len > 0:
      result.add field("msgid_plural", entry.plural)
      # Show at least two forms, so that a template is ready to fill in.
      for formIndex in 0 ..< max(entry.translations.len, 2):
        result.add field("msgstr[" & $formIndex & "]",
          if formIndex < entry.translations.len: entry.translations[formIndex] else: "")
    else:
      result.add field("msgstr", if entry.translations.len > 0: entry.translations[0] else: "")

proc isHeader(entry: PoEntry): bool =
  ## The header is the translation of the empty text.
  entry.singular.len == 0 and not entry.hasContext

proc isUsable(entry: PoEntry): bool =
  ## Whether the translation goes into the `.mo` file: neither fuzzy nor empty.
  "fuzzy" notin entry.flags and entry.translations.anyIt(it.len > 0)

proc compilePo*(text: string): string =
  ## `.po` source to `.mo` bytes. Fuzzy and untranslated entries are left out.
  var pairs: seq[(string, string)]
  for entry in parsePo(text):
    # Skipped texts appear in the original language. The header is always kept, as
    # it contains the plural rule.
    if not entry.isHeader and not entry.isUsable: continue
    # The key in the `.mo` file: [context \4] singular [\0 plural].
    var original = entry.singular
    if entry.hasContext: original = entry.context & "\4" & original
    if entry.plural.len > 0: original.add "\0" & entry.plural
    # All plural forms become one text.
    pairs.add (original, entry.translations.join("\0"))
  buildMo(pairs)

proc placeholders(text: string): OrderedTable[string, string] =
  ## Placeholders of `text`: `%d`, `%1$s`, `$1`, `$name`, `$#` and `{name}`.
  ## The key identifies the argument, the value is the spelling in the text. `%s`
  ## and `%1$s` have the same key, so translators may number and reorder them.
  const Conversions = {'d', 's', 'f', 'F', 'u', 'x', 'X'}
  var position = 0
  var unnumberedPercent, unnumberedDollar = 0

  proc skip(characters: set[char]): string =
    ## Consumes and returns all following `characters`.
    while position < text.len and text[position] in characters:
      result.add text[position]
      inc position

  while position < text.len:
    let start = position
    let introducer = text[position]
    inc position
    case introducer
    of '%', '$':
      # Doubled, the character stands for itself.
      if position < text.len and text[position] == introducer:
        inc position
      elif introducer == '%':
        # %[number$][flags][width][.precision]conversion
        var number = skip(Digits)
        if number.len > 0 and position < text.len and text[position] == '$':
          inc position
        else:
          # The digits were flags or width, so read them again.
          number = ""
          position = start + 1
        discard skip({'-', '+', '#', '0', '\''})
        discard skip(Digits)
        if position < text.len and text[position] == '.':
          inc position
          discard skip(Digits)
        if position < text.len and text[position] in Conversions:
          if number.len == 0:
            inc unnumberedPercent
            number = $unnumberedPercent
          result["%" & number & text[position]] = text[start .. position]
          inc position
        else:
          # An ordinary percent sign, as in "100 % sure".
          position = start + 1
      elif position < text.len and text[position] == '#':
        inc position
        inc unnumberedDollar
        result["$" & $unnumberedDollar] = "$#"
      else:
        # `$name` and `${name}` mean the same.
        let isBraced = position < text.len and text[position] == '{'
        if isBraced: inc position
        let name = skip(IdentChars)
        if isBraced: discard skip({'}'})
        if name.len > 0: result["$" & name] = text[start ..< position]
    of '{':
      let name = skip(IdentChars)
      if name.len > 0 and position < text.len and text[position] == '}':
        inc position
        result["{" & name] = text[start ..< position]
    else: discard

proc frequentForms(header: string): set[uint8] =
  ## Indexes of the plural forms that stand for many different counts. The others,
  ## such as the form for exactly 1, may do without the number: "one file".
  let rule = pluralRule(header)
  var countsPerForm: CountTable[int]
  for count in 0 .. 200: countsPerForm.inc rule.form(count)
  for formIndex, counts in countsPerForm:
    if counts >= 5 and formIndex in 0 .. 255: result.incl uint8(formIndex)

proc placeholderWarnings*(text: string): seq[string] =
  ## Checks `.po` source for translations whose placeholders do not match the
  ## original, for example `%s` instead of `%d`. Returns one message per mistake.
  var frequent = frequentForms("")
  for entry in parsePo(text):
    if entry.isHeader:
      # The header comes first and contains the plural rule of the language.
      for line in entry.translations[0].splitLines:
        if line.toLowerAscii.startsWith("plural-forms:"):
          frequent = frequentForms(line[line.find(':') + 1 .. ^1])
      continue
    if not entry.isUsable: continue

    let hasPlural = entry.plural.len > 0
    # What the program fills in. With plural, the original singular may lack the
    # number, so the plural decides what is required.
    let required = placeholders(if hasPlural: entry.plural else: entry.singular)
    var allowed = required
    for key, spelling in placeholders(entry.singular): allowed[key] = spelling

    for formIndex, translation in entry.translations:
      # A missing form is untranslated, not wrong.
      if translation.len == 0: continue
      let found = placeholders(translation)
      var problems: seq[string]
      if not hasPlural or uint8(min(formIndex, 255)) in frequent:
        for key, spelling in required:
          if key notin found: problems.add "missing " & spelling
      for key, spelling in found:
        if key notin allowed: problems.add "unexpected " & spelling
      if problems.len > 0:
        # Enough of the original to find the entry in the file.
        var title = entry.singular.replace("\n", " ")
        if title.runeLen > 60: title = title.runeSubStr(0, 57) & "..."
        let form = if hasPlural: " msgstr[" & $formIndex & "]" else: ""
        result.add "\"" & title & "\"" & form & ": " & problems.join(", ")

proc compilePoFile*(sourcePath, targetPath: string) =
  ## Compiles the `.po` file `sourcePath` to the `.mo` file `targetPath`.
  ## Raises `PoError` if both are the same file; on errors in the source an
  ## existing target is left untouched.
  # `sameFile` also recognizes other spellings of the same path.
  if fileExists(targetPath) and sameFile(sourcePath, targetPath):
    raise newException(PoError, "output would overwrite the input: " & sourcePath)
  # The source is compiled completely before the target is opened.
  writeFile(targetPath, compilePo(readFile(sourcePath)))
