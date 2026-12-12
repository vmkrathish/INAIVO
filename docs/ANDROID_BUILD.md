# Android build (Flutter app in `apps/mobile`)

## Why the Android build used to fail
The project was created for web only (`.metadata` lists `root` and `web`), so `apps/mobile/android/` never existed and Flutter could not find `android/app/build.gradle`.
The Android platform was added with `flutter create --platforms=android` (nothing in `lib/`, `pubspec.yaml` or `test/` was touched), then adjusted:

| Setting | Value | Why |
|---|---|---|
| Application ID / namespace | `com.inaivo.app` | none existed before; change it only before the first Play Store upload |
| App name | `Inaivo` | `android:label` |
| Android Gradle Plugin / Gradle / Kotlin | 8.11.1 / 8.14.3 / 2.2.20 | Flutter's default AGP 9 breaks either `file_picker` 11 or the Firebase plugins (they need opposite Kotlin modes). AGP 8.11 works with both |
| minSdk / targetSdk / compileSdk | Flutter defaults (24 / 36 / 36) | |
| Permissions | `INTERNET` (+ `ACCESS_NETWORK_STATE` from a plugin) | notification, wake-lock and C2DM permissions added by the unused Firebase packages are removed |
| Network | HTTPS only in release; the debug build allows plain HTTP for the emulator | `src/debug/AndroidManifest.xml` |
| Backups | disabled | tokens live in secure storage |
| Icons | adaptive icon + legacy icons built from the existing logo | `tool/make_android_icons.py` (no redrawing) |
| Release minify/shrink | off | no custom ProGuard rules are maintained |

## API address
`lib/data/api_client.dart`: every build defaults to the production API `https://inaivo.onrender.com`. A release build (the APK) ignores any `--dart-define=API_BASE` that is not `https://`, so it can never fall back to a local server and never depends on a computer being switched on.

## Release signing
`android/key.properties` (git-ignored) points at a keystore outside the repo. Without it the release build stops with instructions; it never falls back to the debug key.
`~/.inaivo/release/inaivo-release.jks` is a **locally generated** key (alias `inaivo`). Back it up somewhere safe: an APK signed with another key cannot update an install signed with this one.
It is fine for sideloading onto your own phones. For the Play Store, create your own upload key and replace `key.properties`.

```
storePassword=...
keyPassword=...
keyAlias=inaivo
storeFile=/absolute/path/to/inaivo-release.jks
```

## Build
```
cd apps/mobile
flutter build apk --release --no-tree-shake-icons
```
Output: `build/app/outputs/flutter-apk/app-release.apk` (a universal APK for arm64, armv7 and x86_64; use `--split-per-abi` for smaller per-phone files).
