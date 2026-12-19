import std/unittest
import i18n/plural

proc forms(header: string, numbers: openArray[int]): seq[int] =
  ## Plural form that the rule in `header` selects for each number.
  let rule = pluralRule(header)
  for number in numbers: result.add rule(number)

# Headers as used by real translations, with counts at the edges of each form.
test "real formulas":
  # German and English: only 1 is singular.
  check forms("nplurals=2; plural=n != 1;", [0, 1, 2]) == @[1, 0, 1]
  # French: 0 is singular as well.
  check forms("nplurals=2; plural=(n > 1);", [0, 1, 2]) == @[0, 0, 1]
  # Polish: 2-4, 22-24 and so on have their own form, but not 12-14.
  check forms("nplurals=3; plural=(n==1 ? 0 : n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2);",
              [1, 2, 5, 12, 22]) == @[0, 1, 2, 2, 1]                  # pl
  # Russian: 21, 31 and so on use the singular again.
  check forms("nplurals=3; plural=(n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2);",
              [1, 2, 11, 21, 25]) == @[0, 1, 2, 0, 2]                 # ru
  # Arabic uses six forms.
  check forms("nplurals=6; plural=(n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : n%100>=3 && n%100<=10 ? 3 : n%100>=11 ? 4 : 5);",
              [0, 1, 2, 3, 11, 100]) == @[0, 1, 2, 3, 4, 5]           # ar

test "spaces around the assignment":
  # Not usual, but valid and accepted by WordPress.
  check forms("nplurals = 2; plural = (n > 1);", [0, 1, 2]) == @[0, 0, 1]

test "broken or hostile input falls back":
  # Missing, not an expression, incomplete and too big a number.
  for brokenHeader in ["", "nplurals=2; plural=system(1);", "nplurals=2; plural=(n",
              "nplurals=2; plural=99999999999999999999999;"]:
    check forms(brokenHeader, [1, 2]) == @[0, 1]
  expect ValueError:
    # Must fail cleanly instead of overflowing the stack.
    var deeplyNested = ""
    for repetition in 1 .. 500: deeplyNested.add '('
    discard parsePluralExpression(deeplyNested)
  # Division by zero must not stop the program.
  check parsePluralExpression("n/0 + n%0")(5) == 0
