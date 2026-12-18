import 'package:sqlite3/wasm.dart';

/// In a browser SQLite runs as WebAssembly (web/sqlite3.wasm, which must
/// match the sqlite3 package's version) and keeps its file in the browser's
/// own IndexedDB storage for this site, so it survives closing the tab.
Future<CommonDatabase> openLocalDatabase(String? databasePath) async {
  final sqlite = await WasmSqlite3.loadFromUrlString('sqlite3.wasm');
  if (databasePath == ':memory:') return sqlite.openInMemory();
  final files = await IndexedDbFileSystem.open(dbName: 'skulgen_local');
  sqlite.registerVirtualFileSystem(files, makeDefault: true);
  return sqlite.open(databasePath ?? '/schoolos_local.db');
}
