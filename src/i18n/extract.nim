## Collects the `tr*` calls of Nim sources into `.pot` entries.
## Uses the parser of the Nim compiler, so strings and comments are exact.
import std/[os, strutils, tables, algorithm]
import "$nim"/compiler/[ast, parser, idents, options, lineinfos]
import ./po

# Parameters of the functions in `i18n.nim` up to the last text, in the same
# order. The names of the functions are normalized, see `normalized`.
const Signatures = {
  "tr": @["domain", "msgid"],
  "trctx": @["domain", "ctx", "msgid"],
  "trplural": @["domain", "singular", "plural"],
  "trpluralctx": @["domain", "ctx", "singular", "plural"],
  "trx": @["msgid", "ctx"],
  "trn": @["singular", "plural"],
  "trnx": @["singular", "plural", "count", "ctx"],
  "trnoop": @["domain", "singular", "plural"],
  "trnxnoop": @["domain", "singular", "plural", "ctx"]}.toTable

type Extractor* = object
  ## Collects the strings of one text domain over any number of sources.
  domain*: string   ## only calls for this domain are collected
  entries*: OrderedTable[(bool, string, string), PoEntry]   ## key: has context, context, singular
  warnings*: seq[string]   ## problems with `file:line`, for the user
  moduleDomain: string     ## from `useDomain` in the current source, or empty
  domainUnknown: bool      ## `useDomain` was called with something unreadable
  constants: Table[string, string]   ## string constants of the current source

proc normalized(name: string): string =
  ## Nim ignores case and underscores after the first character.
  if name.len > 0:
    result = name[0] & name[1 .. ^1].replace("_", "").toLowerAscii

proc identName(node: PNode): string =
  ## Name of an identifier node, also in backticks; empty for other nodes.
  case node.kind
  of nkIdent: node.ident.s
  of nkAccQuoted: (if node.len == 1: identName(node[0]) else: "")
  else: ""

proc literal(node: PNode, value: var string): bool =
  ## Appends the text of a string literal, or of literals joined with `&`, to
  ## `value`. Returns false if `node` is anything else.
  case node.kind
  # The three ways to write a string: "x", r"x" (also tr"x") and triple quotes.
  of nkStrLit, nkRStrLit, nkTripleStrLit:
    value.add node.strVal
    true
  # Parentheses around a string change nothing.
  of nkPar:
    node.len == 1 and literal(node[0], value)
  # Long texts are often split with `&`, which the compiler would join as well.
  of nkInfix:
    node.len == 3 and identName(node[0]) == "&" and
      literal(node[1], value) and literal(node[2], value)
  else: false

proc translatorComment(sourceLines: seq[string], lineNumber: int): string =
  ## `# translators: ...` above the call, or `#[translators: ...]#` on its line.
  # Positions that do not exist have no comment.
  if lineNumber < 1 or lineNumber > sourceLines.len: return
  # Lines are counted from 1, the sequence from 0.
  let callLine = sourceLines[lineNumber - 1]
  var markerPosition = callLine.find("translators:")
  # An inline comment in the line of the call wins.
  if markerPosition >= 0 and '#' in callLine[0 ..< markerPosition]:
    let commentEnd = callLine.find("]#", markerPosition)
    return callLine[markerPosition ..< (if commentEnd < 0: callLine.len else: commentEnd)].strip
  # Otherwise go up through the comment lines directly above the call. They count
  # only if one of them starts with the marker.
  var commentLines: seq[string]
  var lineIndex = lineNumber - 2
  while lineIndex >= 0 and sourceLines[lineIndex].strip.startsWith("#"):
    # Remove the comment characters, keep the text.
    let commentText = sourceLines[lineIndex].strip.strip(chars = {'#', '[', ']', ' '})
    commentLines.insert(commentText, 0)
    # This is where the comment starts; everything collected so far follows it.
    if commentText.startsWith("translators:"): return commentLines.join(" ").strip
    dec lineIndex

proc domainValue(extractor: Extractor, node: PNode, value: var string): bool =
  ## Like `literal`, but also accepts a string constant of the same source, because
  ## programs usually keep their domain in one.
  if literal(node, value): return true
  let name = normalized(identName(node))
  if name in extractor.constants:
    value = extractor.constants[name]
    return true

proc isShortForm(functionName: string, arguments: seq[PNode]): bool =
  ## Whether a call of an overloaded function leaves out the domain.
  for argument in arguments:
    if argument.kind == nkExprEqExpr and normalized(identName(argument[0])) == "domain":
      return false
  case functionName
  # `tr("text", ["argument"])` or `tr("text", @["argument"])`
  of "tr":
    arguments.len < 2 or arguments[1].kind == nkBracket or
      (arguments[1].kind == nkExprEqExpr and
       normalized(identName(arguments[1][0])) == "args") or
      (arguments[1].kind == nkPrefix and identName(arguments[1][0]) == "@")
  of "trnoop", "trnxnoop": arguments.len < Signatures[functionName].len
  else: false

proc addCall(extractor: var Extractor, functionName: string, arguments: seq[PNode],
             fileName: string, lineNumber: int, sourceLines: seq[string]) =
  ## Adds one `tr*` call to the entries if it belongs to the wanted domain.
  ## Calls whose texts are not string literals become warnings.
  var parameterNames = Signatures[functionName]
  if isShortForm(functionName, arguments): parameterNames.delete 0
  # Assign the arguments to the parameters, by name or by position.
  var argumentByName: Table[string, PNode]
  for argumentIndex, argument in arguments:
    if argument.kind == nkExprEqExpr:
      argumentByName[normalized(identName(argument[0]))] = argument[1]
    elif argumentIndex < parameterNames.len:
      argumentByName[parameterNames[argumentIndex]] = argument

  # Shown to translators as the origin of the text.
  let location = fileName & ":" & $lineNumber
  var allLiteral = true
  proc text(parameterName: string): string =
    ## Literal value of an argument; clears `allLiteral` if there is none.
    if parameterName notin argumentByName or not literal(argumentByName[parameterName], result):
      allLiteral = false

  var domain = ""
  if "domain" in parameterNames:
    # The domain has to be known now, otherwise the text cannot be assigned to a
    # `.pot` file.
    if "domain" notin argumentByName or
        not extractor.domainValue(argumentByName["domain"], domain):
      extractor.warnings.add location &
        ": domain is neither a string literal nor a constant of this file"
      return
  # `useDomain` already caused a warning, one for every text would not help.
  elif extractor.domainUnknown: return
  elif extractor.moduleDomain.len > 0: domain = extractor.moduleDomain
  # Here `trNooped` decides later, so the text belongs to whichever domain is being
  # extracted.
  elif functionName.endsWith("noop"): domain = extractor.domain
  else: domain = "default"
  # Texts of other domains go into their own files.
  if domain != extractor.domain:
    # Two strings are domain and text, so a list in a variable looks like a text.
    if functionName == "tr" and arguments.len == 2 and "msgid" in argumentByName and
        not literal(argumentByName["msgid"], domain):
      extractor.warnings.add location & ": tr needs string literals; write " &
        "arguments of the short form as [...]"
    return

  # Fill the entry with the arguments that this function has.
  var entry = PoEntry()
  entry.singular = text(if "msgid" in parameterNames: "msgid" else: "singular")
  if "plural" in parameterNames: entry.plural = text("plural")
  if "ctx" in parameterNames:
    entry.context = text("ctx")
    entry.hasContext = entry.context.len > 0
  # Variables have no value before the program runs, so they cannot be
  # extracted.
  if not allLiteral:
    extractor.warnings.add location & ": " & functionName & " needs string literals"
    return
  # An empty msgid is reserved for the header.
  if entry.singular.len == 0: return

  let entryKey = (entry.hasContext, entry.context, entry.singular)
  # The same text can occur several times: keep one entry with all references.
  if entryKey notin extractor.entries: extractor.entries[entryKey] = entry
  # One place may use the text with a plural and another one without.
  if entry.plural.len > 0: extractor.entries[entryKey].plural = entry.plural
  extractor.entries[entryKey].references.add location
  # The same comment at several places is shown only once.
  let comment = translatorComment(sourceLines, lineNumber)
  if comment.len > 0 and comment notin extractor.entries[entryKey].extractedComments:
    extractor.entries[entryKey].extractedComments.add comment

proc walk(extractor: var Extractor, node: PNode, fileName: string, sourceLines: seq[string]) =
  ## Searches `node` and everything below it for `tr*` calls.
  if node == nil: return
  # `receiver` is the part before the dot, as in `receiver.callee(...)`.
  var callee, receiver: PNode = nil
  var arguments: seq[PNode]
  case node.kind
  of nkCall, nkCommand, nkCallStrLit:
    # The first child is the function, the others are the arguments.
    callee = node[0]
    for argumentIndex in 1 ..< node.len: arguments.add node[argumentIndex]
    if callee.kind == nkDotExpr and callee.len == 2:
      # In `"x".tr()` the receiver is the first argument, but in `i18n.tr("x")`
      # it is only the module name.
      receiver = callee[0]
      if identName(callee[0]) != "i18n": arguments.insert(callee[0], 0)  # "x".tr()
      callee = callee[1]
  of nkDotExpr:
    var ignored = ""
    # Without parentheses, so only a string before the dot makes it a call.
    if node.len == 2 and literal(node[0], ignored):   # "x".tr
      callee = node[1]
      arguments = @[node[0]]
  else: discard

  # Remember `const Domain = "app"`, also with an export marker and pragmas.
  if node.kind == nkConstDef:
    var value = ""
    if literal(node[^1], value):
      var name = node[0]
      if name.kind == nkPragmaExpr: name = name[0]
      if name.kind == nkPostfix: name = name[1]
      extractor.constants[normalized(identName(name))] = value

  # `callee` is now the function name in all spellings: `tr(x)`, `tr"x"`,
  # `i18n.tr(x)`, `x.tr()` and `x.tr`.
  if callee != nil:
    let functionName = normalized(identName(callee))
    if functionName == "usedomain" and arguments.len == 1:
      extractor.moduleDomain = ""
      extractor.domainUnknown =
        not extractor.domainValue(arguments[0], extractor.moduleDomain)
      if extractor.domainUnknown:
        extractor.warnings.add fileName & ":" & $node.info.line & ": useDomain needs " &
          "a string literal or a constant of this file; short forms are missing"
    elif functionName in Signatures:
      extractor.addCall(functionName, arguments, fileName, int(node.info.line), sourceLines)

  # These kinds are leaves without children.
  if node.kind notin {nkNone .. nkNilLit}:
    # Calls can be nested anywhere, so visit all children.
    for childIndex, child in node.pairs:
      # the `.tr` of "x".tr(...) belongs to this call, do not count it again
      extractor.walk(if childIndex == 0 and receiver != nil: receiver else: child,
                     fileName, sourceLines)

proc extractSource*(extractor: var Extractor, source, fileName: string) =
  ## Adds all translatable strings of one Nim source. `fileName` is only used
  ## for references and warnings.
  # `useDomain` and constants count only for their own module.
  extractor.moduleDomain = ""
  extractor.domainUnknown = false
  extractor.constants.clear()
  # Collect errors instead of printing them, and go on with the next file.
  var parseErrors: seq[string]
  # Only the parser of the compiler runs. The source is neither checked nor
  # executed, so its imports need not be available.
  let compilerConfig = newConfigRef()
  var syntaxTree: PNode = nil
  try:
    syntaxTree = parseString(source, newIdentCache(), compilerConfig, fileName, 0,
      proc (callbackConfig: ConfigRef, location: TLineInfo,
            messageKind: TMsgKind, messageText: string) =
        # Errors only; hints and warnings about style do not matter here.
        if messageKind < warnMin:
          parseErrors.add fileName & ":" & $location.line & ": " & messageText)
  except CatchableError, Defect:   # the compiler's parser crashes on some broken files
    parseErrors.add fileName & ": cannot be parsed, its strings are missing"
  extractor.warnings.add parseErrors
  # Does nothing if the tree is nil after a crash.
  extractor.walk(syntaxTree, fileName, source.splitLines)

proc extractDir*(extractor: var Extractor, directory: string) =
  ## Adds the strings of all `.nim` files below `directory`, sorted by path and
  ## without `nimcache`.
  var fileNames: seq[string]
  for path in walkDirRec(directory, relative = true):
    if path.endsWith(".nim") and "nimcache" notin path:
      # Forward slashes everywhere, so the `.pot` is the same on all systems.
      fileNames.add path.replace('\\', '/')
  # The order of the file system is arbitrary; sorting keeps the `.pot` stable
  # and its diffs small.
  fileNames.sort()
  for fileName in fileNames:
    extractor.extractSource(readFile(directory / fileName), fileName)

proc toPot*(extractor: Extractor): string =
  ## Returns the collected entries as `.pot` source with a header to fill in.
  # The header comes first. The translator replaces INTEGER and EXPRESSION with
  # the plural rule of the language.
  var entries = @[PoEntry(translations: @[
    "MIME-Version: 1.0\nContent-Type: text/plain; charset=UTF-8\n" &
    "Content-Transfer-Encoding: 8bit\n" &
    "Plural-Forms: nplurals=INTEGER; plural=EXPRESSION;\n" &
    "X-Domain: " & extractor.domain & "\n"])]
  for entry in extractor.entries.values: entries.add entry
  writePo(entries)
