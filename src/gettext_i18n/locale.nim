## Counterpart of WordPress' WP_Locale: names, numbers, dates.
## The msgids and contexts match WordPress, so its `.mo` files work here.
## Dates take PHP format characters, so translators can translate the format.
##
## .. code-block:: nim
##   setLocale "de_DE"
##   registerTextDomain "default", "lang"
##   echo monthName(3)                      # März
##   echo formatNumber(1234.5, 2)           # 1.234,50
##   echo formatDate("l, j. F Y", now())    # Donnerstag, 5. März 2026
##
## Without a translation everything appears in English.
import std/[times, strutils, math]
import ../gettext_i18n

# -- names ---------------------------------------------------------------

# Every name is a separate call with a literal text, because `makepot` can only
# find literals.

proc weekdayName*(day: range[0..6]): string =
  ## Full name; 0 is Sunday.
  ## PHP and WordPress count weekdays this way, `std/times` starts with Monday.
  case day
  of 0: tr("Sunday")
  of 1: tr("Monday")
  of 2: tr("Tuesday")
  of 3: tr("Wednesday")
  of 4: tr("Thursday")
  of 5: tr("Friday")
  of 6: tr("Saturday")

# "T" stands for Tuesday and Thursday, "S" for Saturday and Sunday. Only the context
# allows translators to give each day its own letter.
proc weekdayInitial*(day: range[0..6]): string =
  ## One-letter abbreviation; 0 is Sunday.
  ## For narrow columns, for example in a calendar.
  case day
  of 0:
    # translators: One-letter abbreviation of the weekday.
    trx("S", "Sunday initial")
  of 1: trx("M", "Monday initial")
  of 2: trx("T", "Tuesday initial")
  of 3: trx("W", "Wednesday initial")
  of 4: trx("T", "Thursday initial")
  of 5: trx("F", "Friday initial")
  of 6: trx("S", "Saturday initial")

proc weekdayAbbrev*(day: range[0..6]): string =
  ## Three-letter abbreviation; 0 is Sunday.
  case day
  of 0: tr("Sun")
  of 1: tr("Mon")
  of 2: tr("Tue")
  of 3: tr("Wed")
  of 4: tr("Thu")
  of 5: tr("Fri")
  of 6: tr("Sat")

proc monthName*(month: range[1..12]): string =
  ## Full name; 1 is January.
  case month
  of 1: tr("January")
  of 2: tr("February")
  of 3: tr("March")
  of 4: tr("April")
  of 5: tr("May")
  of 6: tr("June")
  of 7: tr("July")
  of 8: tr("August")
  of 9: tr("September")
  of 10: tr("October")
  of 11: tr("November")
  of 12: tr("December")

# The same msgids as in `monthName`, told apart by the context "genitive".
proc monthGenitive*(month: range[1..12]): string =
  ## Genitive form, used next to a day in some languages; 1 is January.
  case month
  of 1: trx("January", "genitive")
  of 2: trx("February", "genitive")
  of 3: trx("March", "genitive")
  of 4: trx("April", "genitive")
  of 5: trx("May", "genitive")
  of 6: trx("June", "genitive")
  of 7: trx("July", "genitive")
  of 8: trx("August", "genitive")
  of 9: trx("September", "genitive")
  of 10: trx("October", "genitive")
  of 11: trx("November", "genitive")
  of 12: trx("December", "genitive")

# The context is needed because of May: its abbreviation is the same as its full
# name in English, but not in every language.
proc monthAbbrev*(month: range[1..12]): string =
  ## Three-letter abbreviation; 1 is January.
  case month
  of 1: trx("Jan", "January abbreviation")
  of 2: trx("Feb", "February abbreviation")
  of 3: trx("Mar", "March abbreviation")
  of 4: trx("Apr", "April abbreviation")
  of 5: trx("May", "May abbreviation")
  of 6: trx("Jun", "June abbreviation")
  of 7: trx("Jul", "July abbreviation")
  of 8: trx("Aug", "August abbreviation")
  of 9: trx("Sep", "September abbreviation")
  of 10: trx("Oct", "October abbreviation")
  of 11: trx("Nov", "November abbreviation")
  of 12: trx("Dec", "December abbreviation")

proc meridiem*(value: string): string =
  ## Translates "am", "pm", "AM" or "PM"; anything else is returned unchanged.
  ## Upper and lower case are separate texts, as languages write them differently.
  case value
  of "am": tr("am")
  of "pm": tr("pm")
  of "AM": tr("AM")
  of "PM": tr("PM")
  else: value

# -- properties of the language --------------------------------------------

# These are not real texts. Translators use them to configure their language, so
# no separate configuration file is needed.

proc isRtl*(): bool =
  ## Whether the active language is written from right to left.
  ## For example to set the `dir` attribute of an HTML page.
  # translators: 'rtl' or 'ltr'. This sets the text direction.
  trx("ltr", "text direction") == "rtl"

proc listItemSeparator*(): string =
  ## Separator between the items of a list, including the space.
  ## Example: `names.join(listItemSeparator())`.
  # translators: Used between list items, there is a space after the comma.
  tr(", ")

proc wordCountType*(): string =
  ## How texts are counted: `words`, `characters_excluding_spaces` or
  ## `characters_including_spaces`. Invalid translations count as `words`.
  # translators: 'words', 'characters_excluding_spaces' or 'characters_including_spaces'. Do not translate into your own language.
  result = trx("words", "Word count type. Do not translate!")
  # Protects callers from typos in a translation.
  if result notin ["characters_excluding_spaces", "characters_including_spaces"]:
    result = "words"

# -- numbers -------------------------------------------------------------

# The msgids are placeholders. If they come back unchanged, there is no
# translation and the English default applies.
proc separators(): tuple[thousands, decimal: string] =
  ## Thousands separator and decimal point of the active locale.
  # translators: thousands separator for numbers, default is ','
  result.thousands = tr("number_format_thousands_sep")
  # translators: decimal point for numbers, default is '.'
  result.decimal = tr("number_format_decimal_point")
  # No translation: use the English separators.
  if result.thousands == "number_format_thousands_sep": result.thousands = ","
  if result.decimal == "number_format_decimal_point": result.decimal = "."
  # a non-breaking space, so numbers do not wrap
  result.thousands = result.thousands.multiReplace(("&nbsp;", "\u00A0"), (" ", "\u00A0"))

proc group(digits, separator: string): string =
  ## Inserts `separator` between every three digits, counted from the right.
  for digitIndex, digit in digits:
    # A separator belongs wherever a multiple of three digits is left.
    if digitIndex > 0 and (digits.len - digitIndex) mod 3 == 0: result.add separator
    result.add digit

proc formatNumber*(number: float, decimals = 0): string =
  ## Formats `number` with the separators of the active locale, rounded to
  ## `decimals` places (at most 20).
  # These have no digits that could be grouped.
  if number.classify in {fcNan, fcInf, fcNegInf}: return $number
  # More than 20 places would only show the noise of the binary number.
  let decimalPlaces = clamp(decimals, 0, 20)
  # Round on the shifted number: 1.234 with 2 places becomes 123.4, then 123,
  # then 1.23.
  let scaleFactor = pow(10.0, decimalPlaces.float)
  let scaledNumber = abs(number) * scaleFactor
  let roundedNumber =
    if scaledNumber >= 1e15: abs(number)   # scaling would lose digits or overflow
    else: round(scaledNumber) / scaleFactor       # half away from zero
  # Always uses a dot, which is then replaced by the local decimal point.
  var numberParts = formatBiggestFloat(roundedNumber, ffDecimal, decimalPlaces).split('.')
  # The part before the dot gets the separators, the part behind it does not.
  let numberSeparators = separators()
  result = group(numberParts[0], numberSeparators.thousands)
  if decimalPlaces > 0: result.add numberSeparators.decimal & numberParts[1]
  # -0.4 without decimals is 0, not -0.
  if number < 0 and roundedNumber != 0: result = "-" & result

proc formatNumber*(number: SomeInteger, decimals = 0): string =
  ## Formats an integer with the separators of the active locale. Exact even
  ## beyond float precision; `decimals` appends zeros.
  # Works on the text, because `abs(low(int64))` would overflow.
  let digits = $number
  let isNegative = digits.startsWith("-")
  let numberSeparators = separators()
  # The sign must not be counted as a digit.
  result = group(if isNegative: digits[1 .. ^1] else: digits, numberSeparators.thousands)
  if isNegative: result = "-" & result
  # An integer has no decimals of its own, so they are all zero.
  if decimals > 0: result.add numberSeparators.decimal & repeat('0', decimals)

# -- dates ---------------------------------------------------------------

proc offset(dateTime: DateTime, separator: string): string =
  ## UTC offset such as `+01:00`, with `separator` between hours and minutes.
  ## `std/times` has no zone names, so this is all there is to show for a zone.
  let secondsEast = -dateTime.utcOffset   # std/times counts seconds west of UTC
  # Calculate without sign, so that hours and minutes are both positive.
  let absoluteMinutes = abs(secondsEast) div 60
  (if secondsEast < 0: "-" else: "+") & intToStr(absoluteMinutes div 60, 2) & separator &
    intToStr(absoluteMinutes mod 60, 2)

proc ordinalSuffix(day: int): string =
  ## English suffix of a day: st, nd, rd or th.
  ## Not translated, as in PHP: other languages should use a format without `S`.
  # The exceptions: 11th, 12th and 13th.
  if day in 11 .. 13: "th"
  elif day mod 10 == 1: "st"
  elif day mod 10 == 2: "nd"
  elif day mod 10 == 3: "rd"
  else: "th"

proc formatDate*(format: string, dateTime: DateTime): string =
  ## Formats `dateTime` with PHP format characters and translated names.
  ## Localized counterpart of WordPress' `wp_date`.
  ##
  ## Put a backslash before a character to show it literally: `"\\Y"`. The format
  ## itself can be translated too, because the order of day and month differs:
  ## `formatDate(tr("F j, Y"), now())`.
  ##
  ## If the language asks for it, a month next to a day is shown in the genitive,
  ## and "F j" is turned into "j F".
  # First pass: expand `r`, so that the names in it are translated as well.
  var expandedFormat = ""
  var position = 0
  while position < format.len:
    # Keep escaped characters escaped for the second pass.
    if format[position] == '\\' and position + 1 < format.len:
      expandedFormat.add format[position .. position + 1]
      inc position, 2
      continue
    # RFC 2822, the date format of e-mails.
    if format[position] == 'r': expandedFormat.add "D, d M Y H:i:s O"
    else: expandedFormat.add format[position]
    inc position

  # Values that several format characters need.
  let
    month = ord(dateTime.month)
    day = int(dateTime.monthday)
    weekday = (ord(dateTime.weekday) + 1) mod 7   # 0 = Sunday
    isoWeekday = ord(dateTime.weekday) + 1             # 1 = Monday
    isoWeekAndYear = dateTime.getIsoWeekAndYear
    # 0 and 12 o'clock are both shown as 12.
    twelveHour = (dateTime.hour + 11) mod 12 + 1
    # translators: If months in your language require a genitive case, translate this to 'on'. Do not translate into your own language.
    usesGenitive = trx("off", "decline months names: on or off") == "on"

  # Second pass: replace every format character by its value.
  position = 0
  while position < expandedFormat.len:
    let formatCharacter = expandedFormat[position]
    case formatCharacter
    # A backslash shows the next character literally.
    of '\\':
      if position + 1 < expandedFormat.len:
        inc position
        result.add expandedFormat[position]
    # Day and week
    of 'd': result.add intToStr(day, 2)                         # 05
    of 'D': result.add weekdayAbbrev(weekday)                   # Thu
    of 'j': result.add $day                                     # 5
    of 'l': result.add weekdayName(weekday)                     # Thursday
    of 'N': result.add $isoWeekday                              # 1 = Monday ... 7 = Sunday
    of 'S': result.add ordinalSuffix(day)                       # st, nd, rd, th
    of 'w': result.add $weekday                                 # 0 = Sunday ... 6 = Saturday
    of 'z': result.add $int(dateTime.yearday)                   # day of the year, from 0
    of 'W': result.add intToStr(int(isoWeekAndYear.isoweek), 2)  # ISO week, 01 to 53
    # Month. Some languages need the genitive next to a day: Polish "marzec", but
    # "5 marca".
    of 'F':
      # The month is next to a day if the format has "F j" or "F d" (day behind) or
      # "j F", "j. F", "d F" or "d. F" (day in front).
      let nextCharacter =
        if position + 2 < expandedFormat.len and expandedFormat[position + 1] == ' ':
          expandedFormat[position + 2]
        else: ' '
      let precedingFormat = expandedFormat[0 ..< position]
      if usesGenitive and nextCharacter in {'j', 'd'}:
        # "F j" becomes "j F". The day is written here, so skip its format
        # character, and also an ordinal suffix behind it.
        result.add (if nextCharacter == 'd': intToStr(day, 2) else: $day)
        result.add " " & monthGenitive(month)
        inc position, 2
        if position + 1 < expandedFormat.len and expandedFormat[position + 1] == 'S': inc position
      elif usesGenitive and (precedingFormat.endsWith("j ") or precedingFormat.endsWith("d ") or
                        precedingFormat.endsWith("j. ") or precedingFormat.endsWith("d. ")):
        result.add monthGenitive(month)
      else:
        result.add monthName(month)
    of 'm': result.add intToStr(month, 2)                       # 03
    of 'M': result.add monthAbbrev(month)                       # Mar
    of 'n': result.add $month                                   # 3
    of 't': result.add $getDaysInMonth(dateTime.month, dateTime.year)  # days in the month
    # Year
    of 'L': result.add $ord(isLeapYear(dateTime.year))          # 1 in a leap year, else 0
    of 'o': result.add $int(isoWeekAndYear.isoyear)             # year of the ISO week, differs around New Year
    of 'Y': result.add intToStr(dateTime.year, 4)               # 2026
    # `floorMod` keeps the result positive for years before 0.
    of 'y': result.add intToStr(floorMod(dateTime.year, 100), 2)  # 26
    # Time
    of 'a': result.add meridiem(if dateTime.hour < 12: "am" else: "pm")  # am or pm
    of 'A': result.add meridiem(if dateTime.hour < 12: "AM" else: "PM")  # AM or PM
    of 'g': result.add $twelveHour                              # 12 hours: 2
    of 'G': result.add $int(dateTime.hour)                      # 24 hours: 14
    of 'h': result.add intToStr(twelveHour, 2)                  # 12 hours: 02
    of 'H': result.add intToStr(int(dateTime.hour), 2)          # 24 hours: 14, with leading zero
    of 'i': result.add intToStr(int(dateTime.minute), 2)        # minutes: 07
    of 's': result.add intToStr(int(dateTime.second), 2)        # seconds: 09
    of 'u': result.add intToStr(dateTime.nanosecond div 1000, 6)  # microseconds, 6 digits
    of 'v': result.add intToStr(dateTime.nanosecond div 1_000_000, 3)  # milliseconds, 3 digits
    # Time zone. std/times has no zone names, so `e` and `T` give the offset
    of 'e', 'T', 'P': result.add offset(dateTime, ":")          # +01:00
    of 'p': result.add (if dateTime.utcOffset == 0: "Z" else: offset(dateTime, ":"))  # like P, but Z for UTC
    of 'O': result.add offset(dateTime, "")                     # +0100
    of 'Z': result.add $(-dateTime.utcOffset)                   # offset in seconds, positive in the east
    # Daylight saving flag, Unix time and ISO 8601
    of 'I': result.add $ord(dateTime.isDst)                     # 1 during daylight saving time, else 0
    of 'U': result.add $dateTime.toTime.toUnix                  # seconds since 1970
    # 2026-03-05T14:07:09+01:00, for machines and therefore never translated.
    of 'c':
      result.add intToStr(dateTime.year, 4) & "-" & intToStr(month, 2) &
        "-" & intToStr(day, 2) &
        "T" & intToStr(int(dateTime.hour), 2) & ":" & intToStr(int(dateTime.minute), 2) &
        ":" & intToStr(int(dateTime.second), 2) & offset(dateTime, ":")
    # Everything else is ordinary text.
    else: result.add formatCharacter
    inc position

  # Catalan shortens "de" before a vowel: "5 d'abril".
  if getLocale() == "ca":
    result = result.multiReplace((" de a", " d'a"), (" de o", " d'o"))
