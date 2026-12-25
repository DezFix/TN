<div align="center">

<img src="assets/icon.png" width="120" alt="TN logo">

# TN

**Notes that feel like a Telegram chat**

[![Release](https://img.shields.io/github/v/release/DezFix/TN?label=release&color=blue)](https://github.com/DezFix/TN/releases/latest)
[![License](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows-blue)

**English** · [Русский](README.ru.md)

[Download](https://github.com/DezFix/TN/releases/latest) · [Website](https://dezfix.github.io/tn/) · [What's new](CHANGELOG.md) · [Report a bug](https://github.com/DezFix/TN/issues)

</div>

TN is a chat with yourself: topics instead of folders, messages instead of files. Write down an idea, tick off a task or dictate a note, and TN keeps it in the right chat and reminds you on time. Notes are stored on your device.

<p align="center">
  <img src="doc/screen/08_chat_list.png" width="230" alt="Chat list with filters">
  <img src="doc/screen/04_chat_notes.png" width="230" alt="Notes chat with a hashtag">
  <img src="doc/screen/10_chat_tasks.png" width="230" alt="Tasks chat with a deadline">
</p>

## Features

- **Chats for every topic.** Notes, tasks, a Kanban board, an RSS channel or orders for your business.
- **Tasks with reminders.** Deadlines, repeats and priorities. A task can be postponed or marked done right from the notification.
- **Dictation.** Speak, and the text appears in the chat. Speech is recognized on your device.
- **Search and tags.** Search covers all chats, and `#tags` are collected by themselves.
- **Home-screen widgets.** Tick off tasks without opening the app, or keep a Kanban board in sight.
- **Backups.** To a folder, Google Drive or Nextcloud. With a password, copies are encrypted.
- **App and chat lock.** Fingerprint or face, pattern or PIN.
- **Six interface languages.** English, Russian, Ukrainian, German, Spanish and French.

## Install

Download one of the files from [Releases](https://github.com/DezFix/TN/releases/latest):

| File | Who it is for |
|---|---|
| `TN-<version>-universal.apk` | Android, if you are not sure which file to choose |
| `TN-<version>-arm64.apk` | Android, most modern phones, smaller download |
| `TN-<version>-x86_64.apk` | Android on x86_64 devices and emulators |
| `TN-<version>-windows-x64.zip` | Windows: unpack it and run the program |

## Quick start

1. Open TN and choose the language and theme.
2. Create a chat: pick a name, type, icon and color.
3. Type a message and send it. In a tasks chat, the send button also asks for the date, time and repeat.

Every chat type and screen is described in the [user guide](docs/GUIDE.md).

## Limitations

- **Android only.** Home-screen widgets, icon shortcuts and the app lock do not work on Windows.
- **The lock is not encryption.** It hides notes inside the app, but the data on the device is not encrypted. Backups are encrypted if you set a password.
- **The first dictation needs the internet.** The speech model for your language, about 40 MB, is downloaded once.
- **Cloud copies are uploaded by hand.** Only copies to a folder are made on a schedule.

## Privacy

Notes and media stay on your device unless you upload a backup yourself. TN goes online to check for updates, load RSS feeds and link previews, download the speech model and work with your cloud.

TN also sends anonymous error reports to Bugsink: the error, app version and system, without chats or personal data. This is on by default. To turn it off, open **Settings** and switch off **Send anonymous reports** at the bottom.

## Documentation

| Document | What it covers |
|---|---|
| [User guide](docs/GUIDE.md) | Chats, tasks, Kanban, business chat, widgets, backups |
| [Development](docs/DEVELOPMENT.md) | Tests, signing, releases, code structure |

## Build

You need Flutter 3.41.4, Java 17, Android NDK 29 and Rust.

```bash
git clone https://github.com/DezFix/TN.git
cd TN
ANDROID_NDK=/path/to/ndk/29.0.14206865 bash tool/build_tinyasr.sh android
flutter pub get
flutter build apk --release
```

The result is `build/app/outputs/flutter-apk/app-release.apk`.

## Support

TN is free and has no ads. If you find it useful, you can support it on [Ko-fi](https://ko-fi.com/dezfix).

## License

[GPL-3.0](LICENSE). Speech is recognized by [TinyASR](https://github.com/dkaraush/tinyasr) from Telegram, also GPL-3.0.
