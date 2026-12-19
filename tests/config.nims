import std/os

switch("path", "$projectDir/../src")

# The CI sets NIM_VERSION. Nimble may pick another compiler than the one in PATH,
# so make sure that the tests really run with the expected version.
let expectedVersion = getEnv("NIM_VERSION")
if expectedVersion notin ["", NimVersion]:
  quit "expected Nim " & expectedVersion & ", but this is " & NimVersion
