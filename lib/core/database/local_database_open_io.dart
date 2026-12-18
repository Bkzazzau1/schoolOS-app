import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';

/// [databasePath] is for tests (`':memory:'`); the app leaves it out and gets
/// its own file in the platform's private support folder.
Future<CommonDatabase> openLocalDatabase(String? databasePath) async {
  final path = databasePath ?? p.join((await getApplicationSupportDirectory()).path, 'schoolos_local.db');
  final db = sqlite3.open(path);
  db.execute('PRAGMA journal_mode = WAL;');
  db.execute('PRAGMA busy_timeout = 5000;');
  return db;
}
