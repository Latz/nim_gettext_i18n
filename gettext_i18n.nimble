version       = "0.5.0"
author        = "latz"
description   = "gettext-style i18n modelled on WordPress l10n"
license       = "MIT"
srcDir        = "src"
# Only the library; the program's source stays out of the package namespace.
installFiles  = @["gettext_i18n.nim"]
installDirs   = @["gettext_i18n"]
bin           = @["i18n_tool"]

requires "nim >= 2.0.0"
