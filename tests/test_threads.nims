# Older versions need it for threads, see `src/i18n.nim`.
when (NimMajor, NimMinor, NimPatch) < (2, 4, 4):
  switch("define", "useMalloc")
