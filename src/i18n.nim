## gettext-style translation, modelled on the WordPress l10n API.
##
## .. code-block:: nim
##   registerTextDomain "default", "lang"   # lang/de_DE.mo
##   echo tr"Hello world"
##   echo trn("%d file", "%d files", 3)
##
## A text domain is a named set of translations, for example one per library.
## Everything without an explicit domain belongs to `default`.
##
## shortcut: all state is global and not thread-safe; move it into a context
## object (or threadvar) when parallel requests need different languages.
import std/[os, tables, sets, strutils]
import i18n/[mo, plural]
when defined(windows):
  import std/widestrs

type
  Catalog = ref object
    ## Content of one `.mo` file. A ref, so that several domains and locales can
    ## share it.
    data: MoData
    rule: PluralRule

  NoopPlural* = object
    ## Untranslated plural strings, made by `trNoop` and `trnxNoop`.
    single*, plural*, context*, domain*: string

var
  catalogByPath: Table[string, Catalog]                   # by file path
  loadedCatalogs: Table[(string, string), seq[Catalog]]  # (locale, domain)
  directoryByDomain: Table[string, string]                # domain -> directory
  attemptedLoads: HashSet[(string, string)]                # just-in-time load done
  errorByPath: OrderedTable[string, string]               # damaged files: path -> message
  currentLocale = ""          # base locale, empty until it is detected
  localeStack: seq[string]    # locales of `switchToLocale`, the last one is active
  fallbackLocales: seq[string]       # set with `setFallbackLocales`
  candidatesLocale = ""              # locale that `cachedCandidates` belongs to
  cachedCandidates: seq[string]      # result of `localeCandidates`

# -- locale --------------------------------------------------------------

proc sanitizeLocale*(name: string): string =
  ## Locale names end up in file paths, so keep only harmless characters.
  for character in name:
    if character in Letters + Digits + {'_', '-'}: result.add character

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
        # Windows writes `de-DE`, gettext `de_DE`.
        result = sanitizeLocale(($localeNameBuffer).replace('-', '_'))
  # `C` and `POSIX` mean "no language".
  if result.len == 0 or result in ["C", "POSIX"]:
    result = "en_US"

proc getLocale*(): string =
  ## The active locale: the one switched to last, otherwise the base locale.
  # A temporary locale hides the base locale.
  if localeStack.len > 0: return localeStack[^1]
  # Detect only once, as this is called for every translation.
  if currentLocale.len == 0: currentLocale = determineLocale()
  currentLocale

proc setLocale*(locale: string) =
  ## Sets the base locale; an empty string means "detect again".
  currentLocale = sanitizeLocale(locale)

proc switchToLocale*(locale: string): bool =
  ## Switches temporarily until `restorePreviousLocale` or `restoreCurrentLocale`.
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
  true

proc restoreCurrentLocale*(): bool =
  ## Undoes all `switchToLocale` calls. Returns false if there were none.
  result = localeStack.len > 0
  localeStack.setLen 0

proc languageOf(locale: string): string =
  ## The language without region: `de` for `de_AT`.
  locale.split('_')[0]

proc setFallbackLocales*(locales: varargs[string]) =
  ## Locales to use when a text is missing in the active one. They only apply
  ## within the same language: with `de_DE`, a user with `de_AT` sees German, but
  ## a user with `fr_FR` still sees the original texts.
  fallbackLocales.setLen 0
  for locale in locales: fallbackLocales.add sanitizeLocale(locale)
  # Compute the candidates again at the next translation.
  candidatesLocale = ""

proc localeCandidates(): seq[string] =
  ## All locales to search, best first. For `de_AT` these are `de_AT`, `de` and
  ## the fallback locales for German.
  let locale = getLocale()
  # Called for every translation, so remember the result for the active locale.
  if locale == candidatesLocale: return cachedCandidates
  # Drop one part after the other: `de_DE_formal`, `de_DE`, `de`.
  var shortened = locale
  while shortened.len > 0:
    result.add shortened
    shortened = shortened[0 ..< max(shortened.rfind('_'), 0)]
  for fallback in fallbackLocales:
    if languageOf(fallback) == languageOf(locale) and fallback notin result:
      result.add fallback
  candidatesLocale = locale
  cachedCandidates = result

proc isLocaleSwitched*(): bool =
  ## Whether a `switchToLocale` is still in effect.
  localeStack.len > 0

# -- text domains --------------------------------------------------------

proc readCatalog(path: string): Catalog =
  ## nil if the file is missing or damaged.
  # Every file is read only once.
  if path in catalogByPath: return catalogByPath[path]
  # The file may have been repaired or removed since the last attempt.
  errorByPath.del path
  # A missing language is normal and not an error.
  if not fileExists(path): return nil
  try:
    let data = parseMo(readFile(path))
    var pluralFormsHeader = ""
    for headerName, headerValue in data.headers:   # WordPress exports lower-case names
      if cmpIgnoreCase(headerName, "Plural-Forms") == 0: pluralFormsHeader = headerValue
    result = Catalog(data: data, rule: pluralRule(pluralFormsHeader))
    catalogByPath[path] = result
  except IOError, ValueError:
    errorByPath[path] = getCurrentExceptionMsg()

proc loadErrors*(): OrderedTable[string, string] =
  ## Path and message of every file that exists but could not be loaded.
  errorByPath

proc loadTextDomain*(domain, moFilePath: string, locale = ""): bool =
  ## Adds `moFilePath` to the domain. Where files overlap, the first one wins;
  ## the file of `registerTextDomain` always comes first.
  # Read first, so that a failure changes nothing.
  let catalog = readCatalog(moFilePath)
  if catalog == nil: return false
  # Without an explicit locale the file belongs to the active one.
  let targetLocale = if locale.len > 0: sanitizeLocale(locale) else: getLocale()
  let localeAndDomain = (targetLocale, domain)
  # Loading the same file twice has no effect.
  if catalog notin loadedCatalogs.getOrDefault(localeAndDomain):
    loadedCatalogs.mgetOrPut(localeAndDomain, @[]).add catalog
  true

proc forgetAttempts(domain: string) =
  ## Lets the registered file of `domain` be loaded again just in time.
  # Keep the attempts of all other domains.
  var remainingAttempts: HashSet[(string, string)]
  for localeAndDomain in attemptedLoads:
    if localeAndDomain[1] != domain: remainingAttempts.incl localeAndDomain
  attemptedLoads = remainingAttempts

proc registerTextDomain*(domain, directory: string) =
  ## Load `directory/domain-locale.mo` (`directory/locale.mo` for "default") on first use.
  directoryByDomain[domain] = directory
  forgetAttempts domain

proc loadRegisteredFile(domain, locale: string) =
  ## Loads the registered file of `domain` for `locale` on first use.
  let localeAndDomain = (locale, domain)
  # Remember the attempt even if it fails. Otherwise every translation would look
  # for a missing file again.
  if domain in directoryByDomain and not attemptedLoads.containsOrIncl(localeAndDomain):
    # `default` belongs to the program itself and needs no name in the file.
    let fileName =
      if domain == "default": locale
      else: domain & "-" & locale
    let catalog = readCatalog(directoryByDomain[domain] / fileName & ".mo")
    # At the front, so the registered file wins over files added earlier.
    if catalog != nil and catalog notin loadedCatalogs.getOrDefault(localeAndDomain):
      loadedCatalogs.mgetOrPut(localeAndDomain, @[]).insert(catalog, 0)

iterator files(domain: string): Catalog =
  ## Catalogs of `domain` in lookup order: those of the active locale, then those
  ## of its fallbacks. Files of fallbacks are loaded only if the search gets there.
  for locale in localeCandidates():
    loadRegisteredFile(domain, locale)
    for catalog in loadedCatalogs.getOrDefault((locale, domain)): yield catalog

proc isTextDomainLoaded*(domain = "default"): bool =
  ## Whether a file is loaded for the active locale or one of its fallbacks.
  ## Does not load one itself.
  for locale in localeCandidates():
    if loadedCatalogs.getOrDefault((locale, domain)).len > 0: return true

proc unloadTextDomain*(domain = "default", reloadable = false): bool =
  ## Unless `reloadable`, the domain is also unregistered, so it is not loaded
  ## again just in time.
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
      var catalogPaths: seq[string]
      for path, cachedCatalog in catalogByPath:
        if cachedCatalog == catalog: catalogPaths.add path
      for path in catalogPaths: catalogByPath.del path   # re-read from disk next time
    loadedCatalogs.del localeAndDomain
  forgetAttempts domain
  if not reloadable: directoryByDomain.del domain

proc translationHeaders*(domain = "default"): OrderedTable[string, string] =
  ## Headers of all files of `domain`; the first file wins.
  for catalog in files(domain):
    for headerName, headerValue in catalog.data.headers:
      # Adds the header only if no earlier file has set it.
      discard result.hasKeyOrPut(headerName, headerValue)

proc availableLanguages*(directory: string): seq[string] =
  ## Locales with a `.mo` file in `directory`. Skips the additional files of
  ## WordPress such as `admin-de_DE.mo`.
  for path in walkFiles(directory / "*.mo"):
    let fileName = path.splitFile.name
    # WordPress splits its translations into several files per language.
    if not (fileName.startsWith("admin-") or fileName.startsWith("ms-") or
            fileName.startsWith("continents-cities")):
      result.add fileName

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

proc trx*(text, context: string, domain = "default"): string =
  ## Translates `text` where `context` tells apart equal texts with different
  ## meanings. Returns `text` itself if there is no translation.
  let match = lookup(text, context, domain)
  # A text may be used with and without plural; without it the first form is the
  # singular.
  if match.catalog == nil: text else: match.translation.split('\0')[0]

proc tr*(text: string, domain = "default"): string =
  ## Translates `text`, or returns it unchanged if there is no translation.
  trx(text, "", domain)

proc trnx*(single, plural: string, count: int, context: string,
           domain = "default"): string =
  ## Like `trn`, with a `context` as in `trx`.
  let match = lookup(single, context, domain)
  if match.catalog == nil:
    # The texts in the source are English, so the English rule applies.
    return if count == 1: single else: plural
  # Every file has its own rule, so use the one that belongs to the match.
  let pluralForms = match.translation.split('\0')
  # A broken rule or a missing form must not crash the program: fall back to the
  # first form.
  let formIndex = match.catalog.rule(count)
  if formIndex >= 0 and formIndex < pluralForms.len and
      pluralForms[formIndex].len > 0:
    pluralForms[formIndex]
  else:
    pluralForms[0]

proc trn*(single, plural: string, count: int, domain = "default"): string =
  ## Translates the form that fits `count`. Without a translation it returns
  ## `single` for 1 and `plural` otherwise. Does not insert the number.
  trnx(single, plural, count, "", domain)

proc trNoop*(single, plural: string, domain = ""): NoopPlural =
  ## Marks plural strings for extraction; translate later with `trNooped`.
  NoopPlural(single: single, plural: plural, domain: domain)

proc trnxNoop*(single, plural, context: string, domain = ""): NoopPlural =
  ## Like `trNoop`, with a `context` as in `trx`.
  NoopPlural(single: single, plural: plural, context: context, domain: domain)

proc trNooped*(noopPlural: NoopPlural, count: int, domain = "default"): string =
  ## Translates strings marked with `trNoop` or `trnxNoop`. The domain given
  ## there takes precedence over `domain`.
  trnx(noopPlural.single, noopPlural.plural, count, noopPlural.context,
       if noopPlural.domain.len > 0: noopPlural.domain else: domain)

proc hasTranslation*(text: string, domain = "default", context = ""): bool =
  ## Whether `text` has a translation in the active locale or its fallbacks.
  lookup(text, context, domain).catalog != nil
