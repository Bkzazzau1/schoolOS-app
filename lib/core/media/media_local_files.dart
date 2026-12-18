/// Where a picked file's bytes wait until they have been uploaded: the app's
/// own folder on a phone or computer, the page's memory in a browser.
library;

export 'media_local_files_io.dart' if (dart.library.js_interop) 'media_local_files_web.dart';
