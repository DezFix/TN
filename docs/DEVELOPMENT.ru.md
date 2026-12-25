# Разработка

[English](DEVELOPMENT.md) · **Русский**

Нужны Flutter 3.41.4, Java 17 и Android NDK 29. CI использует те же версии.

## Основные команды

```bash
flutter pub get
flutter run
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test
```

| Команда | Результат |
|---|---|
| `flutter build apk --release` | `build/app/outputs/flutter-apk/app-release.apk` |
| `flutter build windows --release` | `build/windows/x64/runner/Release/` |
| `flutter clean` | Удаляет файлы сборки |
| `dart run tool/audit_i18n.dart` | Показывает ключи перевода, которые различаются между языками |

Для Google Drive нужен клиент OAuth: передайте `TN_GDRIVE_CLIENT_ID` и `TN_GDRIVE_CLIENT_SECRET` через `--dart-define`.

## Подпись релиза

Ключи берутся из `android/key.properties` или из переменных окружения: `TN_STORE_FILE`, `TN_STORE_PASS`, `TN_KEY_ALIAS` и `TN_KEY_PASS`. Образец лежит в `android/key.properties.example`. Не добавляйте `key.properties` в коммит.

Обновление встаёт поверх старой версии, только если обе подписаны одним ключом.

## Выпуск новой версии

1. Поднимите версию в `pubspec.yaml` и в `appBuildVersion` в файле `lib/src/app_update.dart`. Тест проверяет, что они совпадают.
2. Добавьте раздел `## [X.Y.Z] - ГГГГ-ММ-ДД` в `CHANGELOG.md` и такой же в `CHANGELOG.ru.md`.
3. Слейте изменения в `main` и отправьте тег:

```bash
git tag vX.Y.Z
git push origin vX.Y.Z
```

GitHub Actions (`.github/workflows/build.yml`) запускает тесты, собирает три APK и архив для Windows и публикует релиз. Тег вида `vX.Y.Z-beta.N` публикуется как предварительная версия.

Раздел из `CHANGELOG.md` становится описанием релиза, а приложение показывает его в окне «Что нового». Поэтому заголовок `## [X.Y.Z]` должен точно совпадать с тегом, а текст должен быть понятен пользователям.

## Структура кода

```text
lib/main.dart                  запуск
lib/screens/                   экраны приложения, по файлу на каждый
lib/src/models.dart            чаты, записи, колонки
lib/src/state.dart             состояние приложения
lib/src/reminders.dart         системные уведомления и их кнопки
lib/src/reminder_engine.dart   какие напоминания пора показать
lib/src/backup.dart            архивы резервных копий
lib/src/backup_crypto.dart     шифрование копий
lib/src/gdrive.dart, cloud.dart, sync.dart   Google Drive, Nextcloud, слияние копий
lib/src/voice_input.dart       кнопка микрофона и панель записи
lib/src/voice_ai.dart, voice_packs.dart      модель речи: выбор, загрузка
lib/src/tiny_asr.dart          вызовы TinyASR, библиотеки распознавания
tool/build_tinyasr.sh          собирает TinyASR для Android и Windows
lib/src/biz.dart               расчёты бизнес-чата
lib/src/app_lock.dart, chat_lock.dart        блокировка приложения и чатов
lib/src/crash_reports.dart     анонимные отчёты об ошибках
lib/src/i18n.dart, biz_i18n.dart             переводы
android/app/src/main/kotlin/   виджеты, будильники и ярлыки
test/                          тесты
doc/screen/                    снимки экрана, их использует и сайт
```
