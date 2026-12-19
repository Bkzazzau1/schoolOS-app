/// Reloading the page, which is how the web app gets its newest build. Does nothing
/// on other platforms.
library;

export 'reload_page_io.dart' if (dart.library.js_interop) 'reload_page_web.dart';
