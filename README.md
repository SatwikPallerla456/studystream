# Tangerine — media server, player, and learning tools

A single Flutter application with **Player** and **Server** device modes. Tangerine
provides the core visual language: charcoal surfaces, orange accents, compact
media controls, sidebar/rail navigation, and video/music/document browsing.
StudyStream provides course libraries, PDFs, learning progress, notes, bookmarks,
and device sync inside that interface. Existing app identifiers and database
records are retained.

Native playback uses libVLC across macOS, Windows, Linux, Android and iOS.
The macOS runner uses the retained MyVLC engine. The development build links
against VLC 3 at `/Applications/VLC.app` by default and bundles its runtime
when assembling the app. Set the Xcode build setting `VLC_APP_PATH` to select
another VLC 3 installation. The preview's platform verification is recorded
separately from feature implementation.

Settings → **Preview MyVLC import** reads a selected `library.json` and previews
local media, progress conflicts and playlists before transactional import. Source
files and credentials remain untouched. Full original MyVLC workflow parity and
the subsequent typed-library/catalog/comics releases remain open. See the
[implementation plan](docs/TANGERINE_MASTER_IMPLEMENTATION_PLAN.md),
[feature matrix](docs/MYVLC_FEATURE_MATRIX.md), and
[compatibility baseline](docs/TANGERINE_BASELINE.md).

Run `python3 scripts/verify-tangerine-native.py` for the synthetic audio/video/PDF
acceptance journey, including protected streaming through libVLC. The video fixture
is embedded only in the integration build. For comparison during development,
`--dart-define=TANGERINE_INTERIM_PLAYER=true` explicitly selects the previous player.

## Choose a device mode

On first launch, choose **Player** to browse local media and connect to another
device through **Network**, or **Server** to open guided setup. Server setup lets
you name the server, choose a port, add media, and start the actual HTTP service.
Approved players can browse and stream local folder libraries. Mirrored libraries
and file-only legacy import collections are not advertised as hosted media.

Server mode shows LAN addresses, a rotating pairing code, approved players, and
start/stop controls. The server can restart when the app opens if enabled. An
explicit stop disables that automatic restart; switching to Player stops hosting
without removing libraries. Server mode can still open media from its libraries.

The same server address opens a **browser player**, with cookie-authenticated
streaming/range requests, media filtering, resume/progress, notes, and bookmarks.
No separate frontend service or JavaScript dependencies are required. Browser
codec and PDF-viewer support varies; native players support additional formats.
Browsers act as clients, not servers.

Native targets are macOS, Windows, Linux, Android, and iOS. Mobile servers run
while the app is open; background service/daemon hosting is not implemented.
Use **Add files** on any native platform to copy selected media into durable app
storage. Desktop **Add folder** keeps source media in place. See
[merge architecture and verification](docs/MEDIA_PLATFORM.md) for feature scope,
platform validation, and the remaining MyVLC capabilities to port.

## Learning locally

- Import folders recursively, refresh manually, cancel scans, and watch supported
  desktop filesystems with debouncing and a manual-refresh fallback.
- Natural lesson ordering, visible missing lessons/sections, metadata editing,
  same-type file relinking, and moved-root relinking in Library settings.
- Full SHA-256 file identity calculated off the UI thread. Unambiguous moves keep
  progress; ambiguous duplicates do not inherit another lesson's history.
- Video/audio controls, track selection, external subtitles, completion,
  previous/next lessons, configurable auto-advance, rewind resume, and serialized
  progress saves. Completed lessons remain completed during replay unless changed
  manually.
- PDF page, zoom, offset and fit controls; text search; positioned notes/bookmarks.
  On macOS, reader controls can recognize text on a scanned page using Apple Vision.
- Search across libraries, sections, filenames, lessons, notes, and bookmarks.
  SQLite filters and caps results rather than loading the whole database per query.
- Light/dark themes, responsive sidebar/rail/bottom navigation, keyboard controls,
  reduced-motion-aware navigation and progress animation, bounded image memory,
  lazy PDF covers, and native macOS video thumbnails.

## Connecting another device

1. On the host, choose **Server**, add media, and select **Start server**.
2. On another device, choose **Player → Network**. Discover nearby
   hosts where subnet broadcasting is supported, or enter the displayed address.
3. Enter a device name and the host's current six-digit pairing code.
4. Browse the mirrored libraries using the normal Libraries screen. Protected
   media and PDFs open using authorization headers. Notes, bookmarks, completion,
   progress, metadata and activity reconcile every 15 seconds while connected.
5. Disconnected edits stay in the local database. Retries back off from 2 to 60
   seconds. **Sync now** retries immediately. Approved devices can be revoked on
   the host; **Disconnect & forget** removes the companion's saved credential.

Tokens use platform secure storage and are excluded from backups. The host stores
only token hashes. Pairing codes expire after ten minutes and rotate after pairing;
failed pairing attempts are rate limited. File serving checks canonical paths
against imported roots, including symlink escapes.

**Transport is authenticated HTTP, without encryption or peer certificates.**
Pairing codes, tokens, learning data and source media can be observed by someone
able to inspect network traffic. Use a trusted private network. UDP discovery is
best effort and may be blocked by routers or OS entitlements; manual entry remains
available. One desktop host is paired at a time. Remote media is streamed, not
cached for offline playback. Sync snapshots are capped at 10 MiB.

## Backups and permissions

Backups contain database records, not source media or pairing tokens. Restore is
transactional: newer local progress/settings survive, and conflicting user content
is retained as deterministic copies. Backups over 64 MiB are rejected. Existing
media paths stay local when matching records already exist.

macOS retains user-selected folder permissions using security-scoped bookmarks.
Unavailable volumes and stale permissions do not cause learning-data deletion.
Android/iOS can import individual files into app storage and connect to another
server. Persistent arbitrary-folder imports through mobile document providers
are not implemented. Background audio
services, OS picture-in-picture and offline media downloads are not integrated.

## Preview installation

The `v1.0.0-preview.1` checkpoint has macOS universal, Debian 13 x64 and Fedora
44 x64 installers. Windows x64 compilation and its Inno Setup installer still
need target verification. The Windows EPUB renderer requires Microsoft Edge
WebView2 Runtime. Android requires API 24 or later and an enabled Android
System WebView. iOS requires iOS 15 or later, uses WKWebView and requests local
network access when pairing or hosting. Mobile hosting runs while Tangerine is open.

On Debian 13, use APT to install the downloaded package and resolve its runtime dependencies.

```sh
sudo apt install ./Tangerine-1.0.0-preview.1-linux-x64.deb
```

On Fedora 44, enable the `philn/wpewebkit` COPR for the EPUB renderer and use DNF
for the installation. Fedora's `dnf5-plugins` package provides the COPR command.
DNF prompts before enabling the repository and installing packages. [DNF COPR documentation](https://dnf5.readthedocs.io/en/latest/dnf5_plugins/copr.8.html)

```sh
sudo dnf install dnf5-plugins
sudo dnf copr enable philn/wpewebkit fedora-44-x86_64
sudo dnf install ./Tangerine-1.0.0-preview.1-fedora44-x64.rpm
```

For macOS distribution, build the release app with a Developer ID Application
identity and hardened runtime enabled. Set `TANGERINE_MACOS_NOTARY_PROFILE` to
the name of a stored notarytool keychain profile when running
`scripts/package-macos.sh`. The packaging script submits and staples the DMG
before placing it in `dist`. The profile and credentials stay in the keychain.
[Apple notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## Development and verification

Verified toolchain: Flutter **3.47.6**, Dart **3.13.5**, macOS/Xcode and Android SDK.
After changing SDKs, regenerate dependency configuration with `flutter pub get`.
Do not edit package caches or `.dart_tool/package_config.json`.

```sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
flutter test integration_test/library_flow_test.dart -d macos
flutter build macos --debug
flutter build apk --debug
flutter build ios --simulator
```

The integration test uses synthetic valid audio and a searchable three-page PDF,
actual native playback/rendering, isolated secure-storage credentials, and a disk
SQLite close/reopen. Network tests use two separate disk databases and a real HTTP
server, including automatic reconnect, revocation, and authenticated range reads.

For isolated interactive checks without opening your normal database:

```sh
flutter run -d macos --dart-define=STUDYSTREAM_DATA_DIR=ui-verification
```

A relative verification directory is created inside the app's own temporary
container. See [VALIDATION.md](VALIDATION.md) for baseline findings, exact check
results, interactive evidence, limitations, and the acceptance checklist.
