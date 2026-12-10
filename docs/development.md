# Development

## Layout

| Path | What's there |
| --- | --- |
| `lib/data` | Models, HTTP client, reconnecting sockets, storage, native bridge |
| `lib/blocs` | All state (flutter_bloc), plus the pure trackpad and keyboard logic |
| `lib/ui` | Screens; the palette comes from the rig's `/theme.css` |
| `android/…/MainActivity.kt` | Share target, volume keys, file picker, gallery save |

## Build and test

```sh
flutter test
flutter build apk --release --split-per-abi
```

## Screenshots

```sh
SHOTS=/some/dir flutter test test/screens_test.dart   # renders every screen to PNG
```

Copy the `*-phone.png` renders into `docs/screenshots`.

## Signing

Release builds use the key described in `android/key.properties` (`storeFile`, `storePassword`,
`keyAlias`, `keyPassword`). Without that file they fall back to the debug key. Never commit the
keystore or `key.properties`; both are git-ignored.

## Releases

1. Bump `version` in `pubspec.yaml`.
2. Tag it with the same version and push the tag:

   ```sh
   git tag v1.0.1 && git push origin v1.0.1
   ```

The **Release APK** workflow runs the tests, builds per-ABI and universal APKs signed with the
release key from the repo secrets (`KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`,
`KEY_PASSWORD`), and publishes them with a `SHA256SUMS` file. It fails if the tag doesn't match
`pubspec.yaml`.
