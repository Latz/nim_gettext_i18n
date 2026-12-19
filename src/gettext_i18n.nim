## gettext-style translation, modelled on the WordPress l10n API.
##
## .. code-block:: nim
##   const Domain = "app"
##   initI18n(Domain, "de_DE")      # lang/app-de_DE.mo next to the program
##   echo tr(Domain, "Hello world")
##   echo trPlural(Domain, "$1 file", "$1 files", 3, 3)
##
##   useDomain Domain               # short forms for the rest of this module
##   echo tr"Hello world"
##   echo trn("$1 file", "$1 files", 3, 3)
##
## A text domain is a named set of translations, for example one per library.
## Short forms belong to the domain of `useDomain`, otherwise to `default`.
##
## All functions can be called from any thread. Threads share the translations and the
## locale of `setLocale`; `switchToLocale` affects only the thread that calls it.
## Before Nim 2.4.4 this needs `-d:useMalloc`. Without it, or with `--mm:refc`, the
## compiler rejects calls from threads as "not GC-safe".
import std/[os, tables, sets, strutils]
import gettext_i18n/[mo, plural]
when defined(windows):
  import std/widestrs

# Any thread can load a catalog, so memory of threads that have ended is freed later.
# The allocator of older Nim versions can crash then: 2.2.8 does, 2.4.4 does not, those
# in between are untested. With `refc` every thread has its own heap.
const CanShareState = compileOption("threads") and
  (defined(useMalloc) or (NimMajor, NimMinor, NimPatch) >= (2, 4, 4)) and
  (defined(gcOrc) or defined(gcArc) or defined(gcAtomicArc))

when CanShareState:
  import std/rlocks

  # Protects all global variables below. Reentrant, because public functions call
  # each other.
  # shortcut: one lock for everything, also while a file is read; use a read-write
  # lock if many threads translate all the time.
  var stateLock: RLock
  initRLock stateLock

  template locked(body: untyped) =
    ## Runs `body` while no other thread uses the state. No reference to a catalog may
    ## leave it, as reference counts are not atomic.
    {.cast(gcsafe).}:
      withRLock stateLock: body
else:
  template locked(body: untyped) =
    ## Without the cast to `gcsafe` the compiler keeps threads out.
    body

# The references are `acyclic`, because ORC keeps a list per thread of everything that
# could be part of a cycle.
type
  Catalog {.acyclic.} = ref object
    ## Content of one `.mo` file. A ref, so that several domains and locales can
    ## share it.
    data: MoData
    rule: PluralRule

  EmbeddedCatalog {.acyclic.} = ref object
    ## A `.mo` file inside the program. It is parsed when it is first needed.
    content: string
    parsed: bool
    catalog: Catalog   ## nil until parsed, and if the content is damaged

  NoopPlural* = object
    ## Untranslated plural strings, made by `trNoop` and `trnxNoop`.
    single*, plural*, context*, domain*: string

const MaxAttempts = 1000   # limit for `attemptedLoads`

var
  # The plural rule can depend on the locale, so the path alone is not enough.
  catalogByFile: Table[(string, string), Catalog]         # (path, locale)
  loadedCatalogs: Table[(string, string), seq[Catalog]]  # (locale, domain)
  embeddedCatalogs: Table[(string, string), seq[EmbeddedCatalog]]   # (locale, domain)
  directoryByDomain: Table[string, string]                # domain -> directory
  attemptedLoads: HashSet[(string, string)]                # just-in-time load done
  errorByPath: OrderedTable[string, string]               # damaged files: path -> message
  currentLocale = ""          # base locale, empty until it is detected
  fallbackLocales: seq[string]       # set with `setFallbackLocales`
  candidates: seq[string]            # locales to search, see `updateCandidates`
  candidatesLocale = ""              # locale that `candidates` belongs to

# Locales of `switchToLocale`, the last one is active. Every thread has its own.
var localeStack {.threadvar.}: seq[string]

# -- locale --------------------------------------------------------------

proc sanitizeLocale*(name: string): string =
  ## Locale names end up in file paths, so keep only harmless characters. Browsers and
  ## Windows write `de-DE`, gettext `de_DE`.
  for character in name:
    if character in Letters + Digits + {'_'}: result.add character
    elif character == '-': result.add '_'

when defined(windows):
  proc getUserDefaultLocaleName(name: WideCString, size: cint): cint
    {.stdcall, dynlib: "kernel32", importc: "GetUserDefaultLocaleName".}
    ## Windows API: writes the user's locale (such as `de-DE`) to `name` and
    ## returns its length, or 0 on failure.

proc determineLocale*(): string =
  ## The locale of the environment / operating system, `en_US` if unknown.
  # Same order as in gettext: the first variable that is set decides.
  for variableName in ["LC_ALL", "LC_MESSAGES", "LANG"]:
    let variableValue = getEnv(variableName)
    # An empty variable counts as not set.
    if variableValue.len > 0:
      # `de_DE.UTF-8@euro` becomes `de_DE`.
      result = sanitizeLocale(variableValue.split({'.', '@'})[0])
      break
  # Windows normally has none of these variables, so ask the system.
  when defined(windows):
    if result.len == 0:
      # 85 is LOCALE_NAME_MAX_LENGTH of the Windows API.
      var localeNameBuffer = newWideCString(85)
      if getUserDefaultLocaleName(localeNameBuffer, 85) > 0:
        result = sanitizeLocale($localeNameBuffer)
  # `C` and `POSIX` mean "no language".
  if result.len == 0 or result in ["C", "POSIX"]:
    result = "en_US"

proc getLocale*(): string =
  ## The active locale: the one switched to last, otherwise the base locale.
  # A temporary locale hides the base locale.
  if localeStack.len > 0: return localeStack[^1]
  locked:
    # Detect only once.
    if currentLocale.len == 0: currentLocale = determineLocale()
    result = currentLocale

proc setLocale*(locale: string) =
  ## Sets the base locale of all threads; an empty string means "detect again".
  locked: currentLocale = sanitizeLocale(locale)

proc switchToLocale*(locale: string): bool =
  ## Switches this thread until `restorePreviousLocale` or `restoreCurrentLocale`.
  ## Returns false if `locale` is empty or already active.
  let newLocale = sanitizeLocale(locale)
  # No entry on the stack for a switch without effect, so the caller must not
  # restore it either.
  if newLocale.len == 0 or newLocale == getLocale(): return false
  localeStack.add newLocale
  true

proc restorePreviousLocale*(): bool =
  ## Undoes the last `switchToLocale`. Returns false if there was none.
  if localeStack.len == 0: return false
  discard localeStack.pop()
  # Free the memory, nobody does it when the thread ends.
  if localeStack.len == 0: localeStack = @[]
  true

proc restoreCurrentLocale*(): bool =
  ## Undoes all `switchToLocale` calls. Returns false if there were none.
  result = localeStack.len > 0
  localeStack = @[]

proc languageOf(locale: string): string =
  ## The language without region: `de` for `de_AT`.
  locale.split('_')[0]

proc setFallbackLocales*(locales: varargs[string]) =
  ## Locales to use when a text is missing in the active one. They only apply
  ## within the same language: with `de_DE`, a user with `de_AT` sees German, but
  ## a user with `fr_FR` still sees the original texts.
  locked:
    fallbackLocales.setLen 0
    for locale in locales: fallbackLocales.add sanitizeLocale(locale)
    candidatesLocale = ""   # compute the candidates again

proc updateCandidates() =
  ## Sets `candidates` to all locales to search, best first. For `de_AT` these are
  ## `de_AT`, `de` and the fallback locales for German.
  # Called for every translation, so do the work only for another locale. Compare in
  # place, because `getLocale` would copy the name.
  if candidatesLocale.len > 0 and candidatesLocale ==
      (if localeStack.len > 0: localeStack[^1] else: currentLocale): return
  let locale = getLocale()
  candidates.setLen 0
  # Drop one part after the other: `de_DE_formal`, `de_DE`, `de`.
  var shortened = locale
  while shortened.len > 0:
    candidates.add shortened
    shortened = shortened[0 ..< max(shortened.rfind('_'), 0)]
  for fallback in fallbackLocales:
    if languageOf(fallback) == languageOf(locale) and fallback notin candidates:
      candidates.add fallback
  candidatesLocale = locale

proc isLocaleSwitched*(): bool =
  ## Whether a `switchToLocale` of this thread is still in effect.
  localeStack.len > 0

# -- text domains --------------------------------------------------------

proc parseCatalog(content, locale: string): Catalog =
  ## Raises `ValueError` if `content` is not a valid `.mo` file.
  let data = parseMo(content)
  var pluralFormsHeader = ""
  for headerName, headerValue in data.headers:   # WordPress exports lower-case names
    if cmpIgnoreCase(headerName, "Plural-Forms") == 0: pluralFormsHeader = headerValue
  Catalog(data: data, rule: pluralRule(pluralFormsHeader, locale))

proc readCatalog(path, locale: string): Catalog =
  ## nil if the file is missing or damaged.
  # Every file is read only once.
  if (path, locale) in catalogByFile: return catalogByFile[(path, locale)]
  # The file may have been repaired or removed since the last attempt.
  errorByPath.del path
  # A missing language is normal and not an error.
  if not fileExists(path): return nil
  try:
    result = parseCatalog(readFile(path), locale)
    catalogByFile[(path, locale)] = result
  except IOError, ValueError:
    errorByPath[path] = getCurrentExceptionMsg()

proc loadErrors*(): OrderedTable[string, string] =
  ## Path and message of every file that exists but could not be loaded. The path
  ## of a catalog from `embedCatalog` is `embedded:domain-locale`.
  locked: result = errorByPath

proc loadTextDomain*(domain, moFilePath: string, locale = ""): bool =
  ## Adds `moFilePath` to the domain. Where files overlap, the first one wins;
  ## the file of `registerTextDomain` always comes first.
  locked:
    # Without an explicit locale the file belongs to the active one.
    let targetLocale = if locale.len > 0: sanitizeLocale(locale) else: getLocale()
    # Read first, so that a failure changes nothing.
    let catalog = readCatalog(moFilePath, targetLocale)
    if catalog == nil: return false
    let localeAndDomain = (targetLocale, domain)
    # Loading the same file twice has no effect.
    if catalog notin loadedCatalogs.getOrDefault(localeAndDomain):
      loadedCatalogs.mgetOrPut(localeAndDomain, @[]).add catalog
    result = true

proc forgetAttempts(domain: string) =
  ## Lets the registered file of `domain` be loaded again just in time.
  # Keep the attempts of all other domains.
  var remainingAttempts: HashSet[(string, string)]
  for localeAndDomain in attemptedLoads:
    if localeAndDomain[1] != domain: remainingAttempts.incl localeAndDomain
  attemptedLoads = remainingAttempts

proc registerTextDomain*(domain, directory: string) =
  ## Load `directory/domain-locale.mo` (`directory/locale.mo` for "default") on first use.
  ## Files that are already loaded stay; call `unloadTextDomain` first to replace them.
  locked:
    directoryByDomain[domain] = directory
    forgetAttempts domain

proc embedCatalog*(domain, locale, moData: string) =
  ## Adds a `.mo` file that is part of the program. Files on disk win over it, so
  ## they can correct it. `staticRead` needs a constant, and its path is relative
  ## to the source file:
  ##
  ## .. code-block:: nim
  ##   const German = staticRead("../lang/app-de_DE.mo")
  ##   embedCatalog("app", "de_DE", German)
  locked:
    let localeAndDomain = (sanitizeLocale(locale), domain)
    # Embedding the same content twice has no effect.
    for embedded in embeddedCatalogs.getOrDefault(localeAndDomain):
      if embedded.content == moData: return
    embeddedCatalogs.mgetOrPut(localeAndDomain, @[]).add EmbeddedCatalog(content: moData)

proc initI18n*(domain: string, locale = "", directory = "") =
  ## Prepares `domain`: its translations are `directory/domain-locale.mo`, by default
  ## in `lang` next to the program. Call it once for every domain.
  ## An empty `locale` keeps the active one, which is detected if none was set.
  locked:
    registerTextDomain(domain, if directory.len > 0: directory else: getAppDir() / "lang")
    if locale.len > 0: setLocale locale

proc embeddedName(domain, locale: string): string =
  ## Stands for the path in `loadErrors`.
  "embedded:" & domain & "-" & locale

proc parseEmbedded(embedded: EmbeddedCatalog, locale, domain: string) =
  ## Parses an embedded catalog on first use; a damaged one is reported once.
  if embedded.parsed: return
  embedded.parsed = true
  try:
    embedded.catalog = parseCatalog(embedded.content, locale)
  except ValueError:
    errorByPath[embeddedName(domain, locale)] = getCurrentExceptionMsg()

proc loadRegisteredFile(domain, locale: string) =
  ## Loads the registered file of `domain` for `locale` on first use.
  let localeAndDomain = (locale, domain)
  # Locales can come from outside, for example from a web browser. Forgetting costs
  # only one more look at the disk.
  if attemptedLoads.len >= MaxAttempts: attemptedLoads.clear()
  # Remember the attempt even if it fails. Otherwise every translation would look
  # for a missing file again.
  if domain in directoryByDomain and not attemptedLoads.containsOrIncl(localeAndDomain):
    # `default` belongs to the program itself and needs no name in the file.
    let fileName =
      if domain == "default": locale
      else: domain & "-" & locale
    let catalog = readCatalog(directoryByDomain[domain] / fileName & ".mo", locale)
    # At the front, so the registered file wins over files added earlier.
    if catalog != nil and catalog notin loadedCatalogs.getOrDefault(localeAndDomain):
      loadedCatalogs.mgetOrPut(localeAndDomain, @[]).insert(catalog, 0)

iterator files(domain: string): Catalog =
  ## Catalogs of `domain` in lookup order: those of the active locale, then those
  ## of its fallbacks. Catalogs are loaded only if the search gets there.
  updateCandidates()
  for locale in candidates:
    loadRegisteredFile(domain, locale)
    # `withValue` gives access without copying the lists.
    loadedCatalogs.withValue((locale, domain), catalogs):
      for catalog in catalogs[]: yield catalog
    embeddedCatalogs.withValue((locale, domain), embeddedList):
      for embedded in embeddedList[]:
        parseEmbedded(embedded, locale, domain)
        if embedded.catalog != nil: yield embedded.catalog

proc isTextDomainLoaded*(domain = "default"): bool =
  ## Whether a file is loaded for the active locale or one of its fallbacks.
  ## Does not load one itself.
  locked:
    updateCandidates()
    for locale in candidates:
      if loadedCatalogs.getOrDefault((locale, domain)).len > 0: return true
      for embedded in embeddedCatalogs.getOrDefault((locale, domain)):
        if embedded.catalog != nil: return true

proc unloadTextDomain*(domain = "default", reloadable = false): bool =
  ## Removes the translations of `domain` in all languages. Returns whether there
  ## were any. Unless `reloadable`, the domain is also unregistered and its embedded
  ## catalogs are removed, so it is not loaded again just in time.
  locked:
    # Collect first: a table must not change while it is being iterated.
    var matchingKeys: seq[(string, string)]
    for localeAndDomain in loadedCatalogs.keys:
      if localeAndDomain[1] == domain:
        matchingKeys.add localeAndDomain
        result = true
    for localeAndDomain in matchingKeys:
      # Also forget the content of the files, so that changes on disk are seen
      # when they are loaded again.
      for catalog in loadedCatalogs[localeAndDomain]:
        # The table is indexed by path, so search for the catalog.
        var cachedFiles: seq[(string, string)]
        for file, cachedCatalog in catalogByFile:
          if cachedCatalog == catalog: cachedFiles.add file
        for file in cachedFiles: catalogByFile.del file   # re-read from disk next time
      loadedCatalogs.del localeAndDomain
    matchingKeys.setLen 0
    for localeAndDomain, embeddedList in embeddedCatalogs:
      if localeAndDomain[1] == domain:
        matchingKeys.add localeAndDomain
        errorByPath.del embeddedName(domain, localeAndDomain[0])
        for embedded in embeddedList:
          if embedded.catalog != nil: result = true
          embedded.catalog = nil
          embedded.parsed = false
    if not reloadable:
      for localeAndDomain in matchingKeys: embeddedCatalogs.del localeAndDomain
    forgetAttempts domain
    if not reloadable: directoryByDomain.del domain

proc translationHeaders*(domain = "default"): OrderedTable[string, string] =
  ## Headers of all files of `domain`; the first file wins.
  locked:
    for catalog in files(domain):
      for headerName, headerValue in catalog.data.headers:
        # Adds the header only if no earlier file has set it.
        discard result.hasKeyOrPut(headerName, headerValue)

proc availableLanguages*(directory: string, domain = "default"): seq[string] =
  ## Locales of `domain` that have a `.mo` file in `directory` or are embedded, in no
  ## particular order.
  let prefix = if domain == "default": "" else: domain & "-"
  for kind, path in walkDir(directory):
    let (_, fileName, extension) = path.splitFile
    if extension == ".mo" and fileName.startsWith(prefix):
      let locale = fileName[prefix.len .. ^1]
      # With a hyphen it is a file of another domain, as in `shop-de_DE`.
      if locale.len > 0 and '-' notin locale: result.add locale
  locked:
    for localeAndDomain in embeddedCatalogs.keys:
      if localeAndDomain[1] == domain and localeAndDomain[0] notin result:
        result.add localeAndDomain[0]

# -- translation ---------------------------------------------------------

proc lookup(text, context, domain: string): tuple[catalog: Catalog, translation: string] =
  ## Finds the first translation; `catalog` is nil if there is none.
  ## `translation` holds all plural forms joined with `\0`.
  # Same key format as in the `.mo` file.
  let entryKey = if context.len > 0: context & "\4" & text else: text
  # The order of the files decides which translation wins.
  for catalog in files(domain):
    let translation = catalog.data.entries.getOrDefault(entryKey)
    # Untranslated here, but another file of the domain may know the text.
    if translation.len > 0 and translation[0] != '\0':
      return (catalog, translation)

proc pluralForm(forms: string, formIndex: int): string =
  ## Cuts one form out of the forms joined with `\0`. A broken rule or a missing
  ## form must not crash the program: then the first form is returned.
  var formStart = 0
  for skipped in 0 ..< formIndex:
    let separator = forms.find('\0', formStart)
    if separator < 0: return pluralForm(forms, 0)
    formStart = separator + 1
  var formEnd = forms.find('\0', formStart)
  if formEnd < 0: formEnd = forms.len
  # The first form is never empty, `lookup` makes sure of that.
  if formEnd == formStart: return pluralForm(forms, 0)
  forms[formStart ..< formEnd]

proc fill(text: string, args: openArray[string]): string =
  ## Replaces `$1`, `$2` ... and `$#` (the next argument), and `$$` by `$`. Anything
  ## else stays as it is: a mistake in a translation must not crash the program.
  # One allocation is enough unless an argument is used several times.
  var capacity = text.len
  for arg in args: capacity += arg.len
  result = newStringOfCap(capacity)
  var position, nextArgument = 0
  while position < text.len:
    let start = position
    inc position
    if text[start] != '$' or position == text.len:
      result.add text[start]
      continue
    var argumentIndex = -1
    case text[position]
    of '$':
      result.add '$'
      inc position
      continue
    of '#':
      argumentIndex = nextArgument
      inc nextArgument
      inc position
    of '1' .. '9':
      var number = 0
      while position < text.len and text[position] in Digits:
        # The limit prevents an overflow; nobody passes that many arguments.
        number = min(number * 10 + ord(text[position]) - ord('0'), 1_000_000)
        inc position
      argumentIndex = number - 1
    else: discard
    if argumentIndex in 0 ..< args.len: result.add args[argumentIndex]
    else: result.add text[start ..< position]

proc findText(domain, context, msgid: string): string =
  ## Translation or original. Must be called within `locked`.
  let match = lookup(msgid, context, domain)
  # A text may be used with and without plural; without it the first form is the
  # singular.
  if match.catalog == nil: msgid else: pluralForm(match.translation, 0)

proc findPlural(domain, context, singular, plural: string, count: int): string =
  ## Form that fits `count`. Must be called within `locked`.
  let match = lookup(singular, context, domain)
  # The texts in the source are English, so the English rule applies.
  if match.catalog == nil: (if count == 1: singular else: plural)
  # Every file has its own rule, so use the one that belongs to the match.
  else: pluralForm(match.translation, match.catalog.rule.form(count))

proc translate(domain, context, msgid: string, args: openArray[string]): string =
  ## Common part of all functions without plural.
  locked: result = findText(domain, context, msgid)
  if args.len > 0: result = fill(result, args)

proc translatePlural(domain, context, singular, plural: string, count: int,
                     args: openArray[string]): string =
  ## Common part of all functions with plural.
  locked: result = findPlural(domain, context, singular, plural, count)
  if args.len > 0: result = fill(result, args)

# All functions return the original text if there is no translation, and insert
# `args` for `$1`, `$2` ... or `$#`.

# -- long forms with an explicit domain

proc tr*(domain, msgid: string, args: varargs[string, `$`]): string =
  ## Translates `msgid`.
  translate(domain, "", msgid, args)

proc trCtx*(domain, ctx, msgid: string, args: varargs[string, `$`]): string =
  ## Translates `msgid`, where `ctx` tells apart equal texts with different meanings.
  translate(domain, ctx, msgid, args)

proc trPlural*(domain, singular, plural: string, count: int,
               args: varargs[string, `$`]): string =
  ## Translates the form that fits `count`. Pass the number in `args` as well if it
  ## should appear in the text.
  translatePlural(domain, "", singular, plural, count, args)

proc trPluralCtx*(domain, ctx, singular, plural: string, count: int,
                  args: varargs[string, `$`]): string =
  ## Like `trPlural`, with a context as in `trCtx`.
  translatePlural(domain, ctx, singular, plural, count, args)

# -- short forms for the domain `default`; `useDomain` hides them with its own.
# `tr` and `trx` take the arguments as a list, because `tr("a", "b")` already means
# domain and text.

proc tr*(msgid: string): string =
  ## Short form of `tr(domain, msgid)`, also as `tr"text"`.
  translate("default", "", msgid, [])

proc tr*(msgid: string, args: openArray[string]): string =
  ## Short form with arguments: `tr("Hello $1", [name])`.
  translate("default", "", msgid, args)

proc trx*(msgid, ctx: string): string =
  ## Short form of `trCtx`. Note the order: first the text, then the context.
  translate("default", ctx, msgid, [])

proc trx*(msgid, ctx: string, args: openArray[string]): string =
  ## Short form of `trCtx` with arguments.
  translate("default", ctx, msgid, args)

proc trn*(singular, plural: string, count: int, args: varargs[string, `$`]): string =
  ## Short form of `trPlural`.
  translatePlural("default", "", singular, plural, count, args)

proc trnx*(singular, plural: string, count: int, ctx: string,
           args: varargs[string, `$`]): string =
  ## Short form of `trPluralCtx`.
  translatePlural("default", ctx, singular, plural, count, args)

# -- marking texts for later

proc trNoop*(domain, singular, plural: string): NoopPlural =
  ## Marks plural strings for extraction; translate later with `trNooped`.
  NoopPlural(single: singular, plural: plural, domain: domain)

proc trNoop*(singular, plural: string): NoopPlural =
  ## Short form for the domain `default`.
  NoopPlural(single: singular, plural: plural)

proc trnxNoop*(domain, singular, plural, ctx: string): NoopPlural =
  ## Like `trNoop`, with a context.
  NoopPlural(single: singular, plural: plural, context: ctx, domain: domain)

proc trnxNoop*(singular, plural, ctx: string): NoopPlural =
  ## Short form for the domain `default`.
  NoopPlural(single: singular, plural: plural, context: ctx)

proc trNooped*(noopPlural: NoopPlural, count: int, args: varargs[string, `$`]): string =
  ## Translates strings marked with `trNoop` or `trnxNoop`, in the domain given
  ## there or in `default`.
  translatePlural(if noopPlural.domain.len > 0: noopPlural.domain else: "default",
                  noopPlural.context, noopPlural.single, noopPlural.plural, count, args)

proc hasTranslation*(domain, msgid: string, ctx = ""): bool =
  ## Whether `msgid` has a translation in the active locale or its fallbacks.
  locked: result = lookup(msgid, ctx, domain).catalog != nil

proc hasTranslation*(msgid: string): bool =
  ## Short form of `hasTranslation(domain, msgid)`. It has no context, because
  ## `hasTranslation("a", "b")` already means domain and text.
  hasTranslation("default", msgid)

template useDomain*(domain: static string) =
  ## Lets the short forms use `domain` from here to the end of the module. Other
  ## modules are not affected, so a library does not disturb the program.
  proc tr(msgid: string): string {.used.} = tr(domain, msgid, [])
  proc tr(msgid: string, args: openArray[string]): string {.used.} =
    tr(domain, msgid, args)
  proc trx(msgid, ctx: string): string {.used.} = trCtx(domain, ctx, msgid, [])
  proc trx(msgid, ctx: string, args: openArray[string]): string {.used.} =
    trCtx(domain, ctx, msgid, args)
  proc trn(singular, plural: string, count: int,
           args: varargs[string, `$`]): string {.used.} =
    trPlural(domain, singular, plural, count, args)
  proc trnx(singular, plural: string, count: int, ctx: string,
            args: varargs[string, `$`]): string {.used.} =
    trPluralCtx(domain, ctx, singular, plural, count, args)
  proc trNoop(singular, plural: string): NoopPlural {.used.} =
    trNoop(domain, singular, plural)
  proc trnxNoop(singular, plural, ctx: string): NoopPlural {.used.} =
    trnxNoop(domain, singular, plural, ctx)
  proc hasTranslation(msgid: string): bool {.used.} = hasTranslation(domain, msgid)
