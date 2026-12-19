## Parser for the C expression in a gettext `Plural-Forms` header.
## The expression comes from a file, so it is interpreted, never executed.
##
## The parser works by recursive descent: every precedence level is one call of
## `level`. The result is a tree that can be applied to any count without parsing
## again. It is plain data and no closures, because ORC must not share closures
## between threads.
import std/[strutils, parseutils]

type
  Operation = enum
    ## The binary operators are written as in C.
    Constant, Count, Not, Choose,
    Or = "||", And = "&&", Equal = "==", Unequal = "!=",
    LessEqual = "<=", GreaterEqual = ">=", Less = "<", Greater = ">",
    Add = "+", Subtract = "-", Multiply = "*", Divide = "/", Modulo = "%"

  Node = object
    operation: Operation
    value: int   ## only for `Constant`
    operands: array[3, int]   ## indexes of the operands in `PluralRule.nodes`

  PluralRule* = object
    ## Maps a count to the index of the plural form to use, see `form`.
    nodes: seq[Node]   ## operands come before their operator, so the root is last

const
  # Limits for input from untrusted files.
  MaxExpressionLength = 1000   # real formulas stay below 300 characters
  MaxNestingDepth = 100
  # Loosest binding first. Within a level, `<=` must come before `<`, because the
  # first operator that matches the input is taken.
  OperatorsByPrecedence = [@[Or], @[And], @[Equal, Unequal],
                           @[LessEqual, GreaterEqual, Less, Greater],
                           @[Add, Subtract], @[Multiply, Divide, Modulo]]
  # Rules for catalogs without a usable header, with the forms in the order of
  # the GNU gettext manual, or of CLDR for languages that the manual does not list. A
  # locale with region comes before its language. Everything else is English.
  RulesByLanguage = {
    "ja ko zh vi th id ms lo my": "0",
    "fr pt_BR": "n > 1",
    "ru uk be sr hr bs": "n%10==1 && n%100!=11 ? 0 : " &
      "n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2",
    "pl": "n==1 ? 0 : n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2",
    "cs sk": "n==1 ? 0 : n>=2 && n<=4 ? 1 : 2",
    "lt": "n%10==1 && n%100!=11 ? 0 : n%10>=2 && (n%100<10 || n%100>=20) ? 1 : 2",
    "lv": "n%10==1 && n%100!=11 ? 0 : n != 0 ? 1 : 2",
    "ro": "n==1 ? 0 : n==0 || (n%100 > 0 && n%100 < 20) ? 1 : 2",
    "sl": "n%100==1 ? 0 : n%100==2 ? 1 : n%100==3 || n%100==4 ? 2 : 3",
    "ga": "n==1 ? 0 : n==2 ? 1 : 2",
    "gd": "n==1 || n==11 ? 0 : n==2 || n==12 ? 1 : n>2 && n<20 ? 2 : 3",
    "ar": "n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : " &
      "n%100>=3 && n%100<=10 ? 3 : n%100>=11 ? 4 : 5",
    "is mk": "n%10!=1 || n%100==11"}

# State while one expression is being parsed.
type Parser = object
  source: string   ## the expression to parse
  position, nestingDepth: int   ## next character to read; open `unary` calls
  rule: PluralRule   ## the nodes found so far

proc accept(parser: var Parser, token: string): bool =
  ## Skips whitespace and consumes `token` if it comes next.
  parser.position += parser.source.skipWhitespace(parser.position)
  if parser.source.continuesWith(token, parser.position):
    parser.position += token.len
    return true

# Forward declaration: `unary` needs it for parentheses, and `ternary` in turn
# reaches `unary` through `level`.
proc ternary(parser: var Parser): int

proc add(parser: var Parser, operation: Operation, operands = [0, 0, 0], value = 0): int =
  ## Appends a node and returns its index, like all parsing procs below.
  parser.rule.nodes.add Node(operation: operation, operands: operands, value: value)
  parser.rule.nodes.high

proc evaluate(rule: PluralRule, nodeIndex, count: int): int =
  ## Value of one node. Truth values are numbers as in C: 0 is false, everything
  ## else is true. Comparisons yield 0 or 1.
  template operand(number: int): int = rule.evaluate(rule.nodes[nodeIndex].operands[number], count)
  let operation = rule.nodes[nodeIndex].operation
  case operation
  of Constant: rule.nodes[nodeIndex].value
  of Count: count
  of Not: ord(operand(0) == 0)
  of Choose: (if operand(0) != 0: operand(1) else: operand(2))
  # Short circuit: Nim's `or` and `and` skip the right side like C does.
  of Or: ord(operand(0) != 0 or operand(1) != 0)
  of And: ord(operand(0) != 0 and operand(1) != 0)
  else:
    # All other operators need both values.
    let left = operand(0)
    let right = operand(1)
    case operation
    of Equal: ord(left == right)
    of Unequal: ord(left != right)
    of LessEqual: ord(left <= right)
    of GreaterEqual: ord(left >= right)
    of Less: ord(left < right)
    of Greater: ord(left > right)
    of Add: left +% right   # wrapping: a hostile file must not raise OverflowDefect
    of Subtract: left -% right
    of Multiply: left *% right
    # Dividing by zero yields 0 instead of raising, and `low(int) div -1`
    # overflows, hence the special case for -1.
    of Divide: (if right == 0: 0 elif right == -1: 0 -% left else: left div right)
    else: (if right == 0 or right == -1: 0 else: left mod right)

proc form*(rule: PluralRule, count: int): int =
  ## Index of the plural form for `count`, starting at 0. The rule comes from a file,
  ## so the index can be negative or too high.
  if rule.nodes.len > 0: result = rule.evaluate(rule.nodes.high, count)

proc unary(parser: var Parser): int =
  ## Parses `!x`, a parenthesised expression, `n` or a number.
  inc parser.nestingDepth
  # Every nesting goes through `unary`, so this one check protects the stack.
  if parser.nestingDepth > MaxNestingDepth: raise newException(ValueError, "expression too deep")
  # Negation applies to the next operand only.
  if parser.accept("!"):
    result = parser.add(Not, [parser.unary(), 0, 0])
  # Parentheses start a whole new expression.
  elif parser.accept("("):
    result = parser.ternary()
    if not parser.accept(")"): raise newException(ValueError, "missing )")
  # The variable: the count to be translated.
  elif parser.accept("n"):
    result = parser.add(Count)
  else:
    # What remains can only be a number.
    var number: int
    # raises ValueError on overflow
    let consumedCharacters = parser.source.parseInt(number, parser.position)
    if consumedCharacters <= 0: raise newException(ValueError, "unexpected input")
    parser.position += consumedCharacters
    result = parser.add(Constant, value = number)
  dec parser.nestingDepth

proc level(parser: var Parser, precedence: int): int =
  ## Parses left-associative operators of the given and all tighter binding
  ## precedences; 0 binds loosest.
  # Past the tightest operators there are only single operands.
  if precedence == OperatorsByPrecedence.len: return parser.unary()
  # Operands bind tighter, so they are parsed one level up. The loop then joins
  # them from left to right: `a - b - c` becomes `(a - b) - c`.
  result = parser.level(precedence + 1)
  var foundOperator = true
  while foundOperator:
    foundOperator = false
    # Look for any operator of this level; stop when none of them follows.
    for operator in OperatorsByPrecedence[precedence]:
      if parser.accept($operator):
        result = parser.add(operator, [result, parser.level(precedence + 1), 0])
        foundOperator = true
        break

proc ternary(parser: var Parser): int =
  ## Parses a complete expression, including a right-associative `?:`.
  result = parser.level(0)
  if parser.accept("?"):
    # Both branches may contain further conditions: `a ? b : c ? d : e`.
    let whenTrue = parser.ternary()
    if not parser.accept(":"): raise newException(ValueError, "missing :")
    result = parser.add(Choose, [result, whenTrue, parser.ternary()])

proc parsePluralExpression*(expression: string): PluralRule =
  ## Raises `ValueError` on anything that is not a valid plural expression.
  # Reject absurd input before doing any work.
  if expression.len > MaxExpressionLength: raise newException(ValueError, "expression too long")
  # The header usually ends with a semicolon that is not part of the expression.
  var parser = Parser(source: expression.strip(chars = Whitespace + {';'}))
  discard parser.ternary()   # the root is the last node
  parser.position += parser.source.skipWhitespace(parser.position)
  # Leftover input means that the expression was only understood in part.
  if parser.position != parser.source.len: raise newException(ValueError, "trailing input")
  parser.rule

proc expressionFor(locale: string): string =
  ## Plural expression for `locale`, or the English one for unknown languages.
  # `pt_BR_formal`, then `pt_BR`, then `pt`.
  var shortened = locale.replace('-', '_')
  while shortened.len > 0:
    for (languages, expression) in RulesByLanguage:
      if shortened in languages.split(' '): return expression
    shortened = shortened[0 ..< max(shortened.rfind('_'), 0)]
  "n != 1"

proc pluralRule*(header: string, locale = ""): PluralRule =
  ## Rule for a whole header value (`nplurals=2; plural=n != 1;`).
  ## If the header is missing or broken, the language of `locale` decides. The header
  ## comes first, because the order of the forms in the file follows it.
  # Skip `nplurals=...;`: an index that is too high is handled when translating.
  let headerParts = header.split(';', maxsplit = 1)
  # `plural=n != 1` contains more than one `=`, so split only at the first.
  let assignment = headerParts[^1].split('=', maxsplit = 1)
  if assignment.len == 2 and assignment[0].strip == "plural":
    try:
      return parsePluralExpression(assignment[1])
    except ValueError:
      discard
  parsePluralExpression(expressionFor(locale))
