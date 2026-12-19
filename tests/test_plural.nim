import std/unittest
import gettext_i18n/plural

proc forms(header: string, numbers: openArray[int]): seq[int] =
  ## Plural form that the rule in `header` selects for each number.
  let rule = pluralRule(header)
  for number in numbers: result.add rule.form(number)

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
  check parsePluralExpression("n/0 + n%0").form(5) == 0

test "rules by locale":
  proc forms(locale: string, counts: varargs[int]): seq[int] =
    ## Form for every count when a file has no plural rule.
    let rule = pluralRule("", locale)
    for count in counts: result.add rule.form(count)
  check forms("de_DE", 0, 1, 2) == @[1, 0, 1]
  check forms("fr_FR", 0, 1, 2) == @[0, 0, 1]
  # Brazil differs from Portugal, also with an addition.
  check forms("pt_BR", 0, 1, 2) == @[0, 0, 1]
  check forms("pt_BR_formal", 0, 1, 2) == @[0, 0, 1]
  check forms("pt_PT", 0, 1, 2) == @[1, 0, 1]
  check forms("ru_RU", 1, 2, 5, 11, 21, 22, 112) == @[0, 1, 2, 2, 0, 1, 2]
  check forms("pl_PL", 1, 2, 5, 12, 21, 22) == @[0, 1, 2, 2, 2, 1]
  check forms("cs_CZ", 0, 1, 4, 5) == @[2, 0, 1, 2]
  check forms("ar", 0, 1, 2, 3, 11, 100) == @[0, 1, 2, 3, 4, 5]
  check forms("ja", 0, 1, 2) == @[0, 0, 0]
  # Unknown languages and no language at all get the English rule.
  for locale in ["xx_YY", "", "_"]: check forms(locale, 0, 1, 2) == @[1, 0, 1]

test "the header of the file comes before the locale":
  check pluralRule("nplurals=2; plural=n != 1;", "ja").form(5) == 1
  # The template of makepot has no usable rule.
  check pluralRule("nplurals=INTEGER; plural=EXPRESSION;", "ru_RU").form(5) == 2
