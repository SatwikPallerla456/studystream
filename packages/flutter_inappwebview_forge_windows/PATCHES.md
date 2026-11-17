# Windows webview dependency

This local dependency uses the Dart and native package sources from
`flutter_inappwebview_forge_windows` 1.0.15. The upstream license is included.
The dependency remains at the version paired with the app's pinned Forge
platform interface. The 1.0.16 archive contains the same affected native code.

The failed MSVC release run identified a wrong argument count in the
autocorrection plugin-script factory, an incorrect qualifier for that factory,
and two optional/vector access errors in the proxy bypass list. This copy fixes
those call sites and preserves the webview's current origin and frame settings.
The Flutter plugin name and native registration ABI are unchanged.
