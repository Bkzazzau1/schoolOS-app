/// Opens the app's own on-device database, wherever the app is running:
/// a file in the app's private folder on a phone or computer, or the
/// browser's own storage (IndexedDB) on the web.
library;

export 'local_database_open_io.dart' if (dart.library.js_interop) 'local_database_open_web.dart';
