## Reading and writing of GNU gettext `.mo` files.
## Context is joined with `\4`, plural forms with `\0`.
##
## Layout of a file, all numbers with 32 bits:
##
## - 7 header numbers: magic, revision, entry count, offset of the table of
##   originals, offset of the table of translations, size and offset of a hash
##   table (optional, not used here)
## - both tables: length and offset of every text
## - the texts, each followed by a NUL that its length does not include
import std/[tables, strutils, algorithm]

# Also reveals the byte order: read the wrong way round it does not match.
const MagicNumber = 0x950412de'u32

type MoData* = object
  headers*: OrderedTable[string, string]   ## from the entry with the empty original
  entries*: Table[string, string]
    ## key: [context \4] singular; value: all plural forms joined with \0

proc parseMo*(data: string): MoData =
  ## Raises `ValueError` on a damaged file.
  template fail(message: string) =
    ## Aborts parsing with a `ValueError`.
    raise newException(ValueError, "mo: " & message)
  # The header alone has 7 numbers of 4 bytes.
  if data.len < 28: fail "file too short"

  var bigEndian = false
  proc word(position: int): int =
    ## Reads the 32-bit number at `position` in the byte order of the file.
    if position < 0 or position > data.len - 4: fail "offset out of range"
    # Collect the bytes from the most to the least significant one.
    var value = 0'u32
    for byteIndex in 0 .. 3:
      value = (value shl 8) or uint32(ord(
        data[position + (if bigEndian: byteIndex else: 3 - byteIndex)]))
    int(value)

  # Little endian is the usual case, so try it first.
  if uint32(word(0)) != MagicNumber:
    bigEndian = true
    if uint32(word(0)) != MagicNumber: fail "bad magic number"
  # The upper half is the major revision; minor ones stay compatible.
  if word(4) shr 16 != 0: fail "unsupported revision"

  # The remaining header fields that matter here.
  let entryCount = word(8)
  let originalsTable = word(12)
  let translationsTable = word(16)
  # An entry needs at least 8 bytes in a table, so a higher count is a lie.
  if entryCount < 0 or entryCount > data.len div 8: fail "bad entry count"

  proc str(tableStart, entryIndex: int): string =
    ## Reads the text of one entry via its length and offset in the table.
    let textLength = word(tableStart + entryIndex * 8)
    let textStart = word(tableStart + entryIndex * 8 + 4)
    # Written so that no sum can overflow: the file may contain any number. The
    # negative values occur where `int` has 32 bits.
    if textLength < 0 or textStart < 0 or textLength > data.len or
        textStart > data.len - textLength:
      fail "string out of range"
    data[textStart ..< textStart + textLength]

  for entryIndex in 0 ..< entryCount:
    let original = str(originalsTable, entryIndex)
    var translation = str(translationsTable, entryIndex)
    # Some tools, such as GlotPress, pad translations with NULs.
    translation.removeSuffix('\0')
    # The header is the translation of the empty text, one `Name: value` per line.
    if original.len == 0:
      for line in translation.splitLines:
        let colonPosition = line.find(':')
        # Lines without a name are ignored.
        if colonPosition > 0:
          result.headers[line[0 ..< colonPosition].strip] = line[colonPosition + 1 .. ^1].strip
    else:
      # The original may be `singular \0 plural`. Only the singular is the key, so
      # a text is found with and without its plural.
      result.entries[original.split('\0')[0]] = translation

proc buildMo*(pairs: openArray[(string, string)]): string =
  ## Returns the bytes of a little-endian `.mo` file.
  ## `pairs` are (original, translation); the header has an empty original.
  # Work on a copy, the caller keeps its order.
  var sorted = @pairs
  # The format requires sorted originals, because gettext searches them binary.
  sorted.sort(proc (leftPair, rightPair: (string, string)): int = cmp(leftPair[0], rightPair[0]))

  proc put(output: var string, value: int) =
    ## Appends `value` as a 32-bit little-endian number.
    for byteIndex in 0 .. 3: output.add char((value shr (8 * byteIndex)) and 0xff)

  let entryCount = sorted.len
  # The texts start after the header (7 * 4 bytes) and both tables (8 bytes per
  # entry each).
  var textOffset = 28 + entryCount * 16
  var offsetTable, stringData: string
  # First all originals, then all translations. This puts the two tables
  # directly one after the other in `offsetTable`.
  for column in 0 .. 1:
    for pair in sorted:
      let text = if column == 0: pair[0] else: pair[1]
      # Table entry: length, then position of the text in the file.
      offsetTable.put text.len
      offsetTable.put textOffset
      # The text itself with its closing NUL.
      stringData.add text
      stringData.add '\0'
      textOffset += text.len + 1

  # Magic, revision, count, both table offsets, then an empty hash table.
  for headerWord in [int(MagicNumber), 0, entryCount, 28, 28 + entryCount * 8, 0,
                     28 + entryCount * 16]:
    result.put headerWord
  # The order of the parts matches the offsets calculated above.
  result.add offsetTable
  result.add stringData
