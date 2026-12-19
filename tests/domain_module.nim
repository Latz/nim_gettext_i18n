## Used by `test_api.nim`: a module with its own text domain.
import gettext_i18n

useDomain "library"

proc libraryText*(): string = tr"Hello"
