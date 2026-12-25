# Development

**English** · [Русский](DEVELOPMENT.ru.md)

You need Flutter 3.41.4, Java 17 and Android NDK 29. CI uses the same versions.

## Everyday commands

```bash
flutter pub get
flutter run
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test
```

| Command | Result |
|---|---|
| `flutter build apk --release` | `build/app/outputs/flutter-apk/app-release.apk` |
| `flutter build windows --release` | `build/windows/x64/runner/Release/` |
| `flutter clean` | Removes build files |
| `dart run tool/audit_i18n.dart` | Shows translation keys that differ between languages |

Google Drive needs an OAuth client: pass `TN_GDRIVE_CLIENT_ID` and `TN_GDRIVE_CLIENT_SECRET` with `--dart-define`.

## Release signing

The keys are read from `android/key.properties` or from environment variables: `TN_STORE_FILE`, `TN_STORE_PASS`, `TN_KEY_ALIAS` and `TN_KEY_PASS`. A sample is in `android/key.properties.example`. Never commit `key.properties`.

An update installs over the old version only if both are signed with the same key.

## Releasing a new version

1. Raise the version in `pubspec.yaml` and in `appBuildVersion` in `lib/src/app_update.dart`. A test checks that they match.
2. Add a `## [X.Y.Z] - YYYY-MM-DD` section to `CHANGELOG.md` and the same section to `CHANGELOG.ru.md`.
3. Merge into `main` and push the tag:

```bash
git tag vX.Y.Z
git push origin vX.Y.Z
```

GitHub Actions (`.github/workflows/build.yml`) runs the tests, builds three APKs and a Windows archive, and publishes the release. A tag such as `vX.Y.Z-beta.N` is published as a prerelease.

The section from `CHANGELOG.md` becomes the release description, and the app shows it as "What's new". So the `## [X.Y.Z]` heading must match the tag exactly, and the text should be written for users.

## Code structure

```text
lib/main.dart                  startup
lib/screens/                   app screens, one file each
lib/src/models.dart            chats, entries, columns
lib/src/state.dart             app state
lib/src/reminders.dart         system notifications and their buttons
lib/src/reminder_engine.dart   which reminders are due
lib/src/backup.dart            backup archives
lib/src/backup_crypto.dart     backup encryption
lib/src/gdrive.dart, cloud.dart, sync.dart   Google Drive, Nextcloud, merging copies
lib/src/voice_input.dart       microphone button and recording panel
lib/src/voice_ai.dart, voice_packs.dart      speech model: choice, download
lib/src/tiny_asr.dart          calls to TinyASR, the recognition library
tool/build_tinyasr.sh          builds TinyASR for Android and Windows
lib/src/biz.dart               business chat calculations
lib/src/app_lock.dart, chat_lock.dart        app and chat lock
lib/src/crash_reports.dart     anonymous error reports
lib/src/i18n.dart, biz_i18n.dart             translations
android/app/src/main/kotlin/   widgets, alarms and shortcuts
test/                          tests
doc/screen/                    screenshots, also used by the website
```
