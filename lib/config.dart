/// Build-time configuration, set with `--dart-define`.
///
/// ```sh
/// flutter run -d chrome --dart-define=HOLDFAST_SERVER=http://192.168.1.20:8787
/// ```
abstract final class Config {
  /// The Holdfast server: hazard sync API plus the region file host.
  ///
  /// Defaults to the local dev server in `server/`. The Android emulator
  /// reaches the host machine at 10.0.2.2 instead of localhost, so pass that
  /// address when running there.
  ///
  /// `/` is the server the app itself was loaded from, for the app in a
  /// browser.
  static final serverUrl = _server == '/' ? Uri.base.origin : _server;
  static const _server = String.fromEnvironment('HOLDFAST_SERVER', defaultValue: 'http://localhost:8787');

  /// Where region files (`<id>.pmtiles`, `<id>.pois.json`) and the
  /// `index.json` listing live. In production this is object storage behind
  /// a CDN; in development the Go server serves `regions/` from the repo.
  static final regionsUrl = _regions.isEmpty ? '$serverUrl/regions' : _regions;
  static const _regions = String.fromEnvironment('HOLDFAST_REGIONS');

  /// Where the squares that saved areas are made of live. See `lib/areas/`.
  static final squaresUrl = _squares.isEmpty ? '$serverUrl/squares' : _squares;
  static const _squares = String.fromEnvironment('HOLDFAST_SQUARES');

  /// The sign-in service in `accounts/`. Empty until it is online: the app
  /// then says nothing about accounts, because there are none.
  static const accountsUrl = String.fromEnvironment('HOLDFAST_ACCOUNTS');
}
