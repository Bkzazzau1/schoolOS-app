/// Saves a file the person asked to export, wherever the app is running: in
/// the app's documents folder on a phone or computer, or as an ordinary
/// browser download on the web. Returns where it went, in words to show.
library;

export 'save_file_io.dart' if (dart.library.js_interop) 'save_file_web.dart';
