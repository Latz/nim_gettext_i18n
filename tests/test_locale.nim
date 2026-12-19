import std/[unittest, os, times]
import gettext_i18n, gettext_i18n/[locale, po]

# A Thursday afternoon with single-digit day, month, minute and second.
let sampleDate = dateTime(2026, mMar, 5, 14, 7, 9, zone = utc())

test "English defaults":
  setLocale "en_US"
  # No file is loaded, so the English texts appear.
  check formatDate("F j, Y g:i a", sampleDate) == "March 5, 2026 2:07 pm"
  check formatDate("D, l N jS z W t L", sampleDate) == "Thu, Thursday 4 5th 63 10 31 0"
  check formatDate("c U \\Y", sampleDate) == "2026-03-05T14:07:09+00:00 1772719629 Y"
  check formatDate("r", sampleDate) == "Thu, 05 Mar 2026 14:07:09 +0000"
  # January 1st can belong to the last week of the old year.
  check formatDate("o-W", dateTime(2027, mJan, 1, zone = utc())) == "2026-53"
  check formatNumber(1234567) == "1,234,567"
  check formatNumber(-1234.5, 2) == "-1,234.50"
  # Half is rounded up, and zero has no sign.
  check formatNumber(2.5) == "3"
  check formatNumber(-0.4) == "0"
  check formatNumber(1e300, 10).len > 400   # used to crash
  # Big amounts must be exact to the last digit.
  check formatNumber(28730558964097.9531, 2) == "28,730,558,964,097.95"
  check formatNumber(65386171996252.6875, 4) == "65,386,171,996,252.6875"
  # PHP fills years up to four digits.
  let earlyDate = dateTime(287, mOct, 4, zone = utc())
  check formatDate("Y c", earlyDate) == "0287 0287-10-04T00:00:00+00:00"
  check not isRtl()
  check listItemSeparator() == ", "
  check wordCountType() == "words"

test "ISO week in the night after a DST change":
  proc zoneInfo(time: Time): ZonedTime =
    ## Time zone with the end of daylight saving time of Berlin in 2027.
    let dstEnd = dateTime(2027, mOct, 31, 1, zone = utc()).toTime
    ZonedTime(time: time, utcOffset: (if time < dstEnd: -7200 else: -3600), isDst: time < dstEnd)
  # The clock went back by one hour earlier on this day.
  let zone = newTimezone("Test/Berlin", zoneInfo, zoneInfo)
  check formatDate("H:i o-W", dateTime(2027, mOct, 31, 22, 30, zone = utc()).inZone(zone)) ==
    "23:30 2027-43"

test "translated, with genitive months":
  let directory = getTempDir() / "nim_i18n_locale_test"
  createDir directory
  # "xx" is an invented locale with Polish month names and right-to-left text.
  writeFile(directory / "xx.mo", compilePo("""
msgid "March"
msgstr "Marzec"

msgctxt "genitive"
msgid "March"
msgstr "marca"

msgctxt "decline months names: on or off"
msgid "off"
msgstr "on"

msgid "number_format_thousands_sep"
msgstr " "

msgid "number_format_decimal_point"
msgstr ","

msgctxt "text direction"
msgid "ltr"
msgstr "rtl"
"""))
  setLocale "xx"
  check loadTextDomain("default", directory / "xx.mo")
  check monthName(3) == "Marzec"
  # Genitive next to a day, also if the format has the month first.
  check formatDate("j F Y", sampleDate) == "5 marca 2026"
  check formatDate("F jS, Y", sampleDate) == "5 marca, 2026"
  # Without a day the normal form is used.
  check formatDate("F Y", sampleDate) == "Marzec 2026"
  check formatNumber(1234.5, 1) == "1\u00A0234,5"
  check isRtl()
