import 'package:web/web.dart' as web;

/// Loads the page again, which fetches the newest build of the web app.
bool reloadPage() {
  web.window.location.reload();
  return true;
}
