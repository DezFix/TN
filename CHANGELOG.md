# Changelog

**English** · [Русский](CHANGELOG.ru.md)

All notable TN releases. The newest section is shown to users inside the
app ("What's new" dialog) — keep entries user-facing and concise, and add
the same section to the Russian copy.

## [1.33.1] - 2026-12-30

### Changes

- **Faster long chats:** chats with thousands of messages open and respond noticeably faster
- **Smoother saving:** with a large number of notes, saving holds up the interface less
- **Start-up:** the chat list no longer waits until all reminders are set again
- **Voice messages:** playing one no longer redraws the whole chat

## [1.33.0] - 2026-12-25

### New

- **New speech recognition:** TinyASR, the open model from Telegram, works on your device. It is downloaded once, about 40 MB instead of 150
- **Dictation language:** choose one of 73 languages in the settings. By default TN uses the language of the app
- **Dictation on Windows** no longer needs any other programs

### Changes

- **One recording in every chat:** tap the microphone or hold it, the panel is the same everywhere. The text is saved, not the audio. Your earlier voice messages stay and can be played
- The old AI model is deleted from your device, which frees about 150 MB
- On Windows, earlier voice messages can be played but no longer turned into text

## [1.32.6] - 2026-12-22

### Fixes

- **Voice messages:** recording no longer gets stuck when the microphone is released too quickly
- **Undo:** a restored note appears right away, and a recurring task returns to its kanban column
- **Reminders:** a postponed reminder no longer rings for a deleted task, forwarded tasks remind on time, and "Done" on Windows silences an order's reminder
- **Tasks:** text typed without pressing "+" is saved, and the date picker opens for any deadline
- **Hashtags:** suggestions follow your typing and never show tags from locked chats; tags in tasks and shared files are kept up to date
- **Backups:** cleanup removes only TN's own archives, the backup password is hidden by default, and notes of deleted chats no longer come back after a sync
- **Links and RSS:** correct Cyrillic and symbols in link previews, and Atom feeds open the article itself
- **Kanban widget:** cards from the fourth column onwards are no longer shown in the first one

## [1.32.5] - 2026-12-21

### New

- **Dictation in every chat:** tap the microphone, speak, tap the check mark. In notes and kanban the text waits in the input field, in tasks and business chats the form opens. Speech is recognised on your device by the same AI model everywhere, up to 3 minutes at a time
- **Task text in the form:** when you create a task, its text is shown in the form and can be corrected before saving

### Changes

- The phone's own speech recognition is no longer used. The AI model (about 150 MB) is downloaded once, if you do not have it yet
- Voice messages work as before: hold the microphone

## [1.32.4] - 2026-12-16

### Changes

- **Flexible lines in an order:** the suggested part and work lines can both be removed, so an order can have only work, only parts or neither
- **Costs at your own expense:** tap the sign of a line and choose "at my expense". The client does not pay for it and does not see it in the receipt, and it lowers your earnings
- **Free jobs:** work with a price of 0 is saved, and the order shows 0 in the feed

## [1.32.3] - 2026-12-16

### Changes

- **One list of parts and work in an order:** a line with a minus is money you spent (a part, a delivery), a line with a plus is what you earned. The client's price and your earnings are added up for you, there is no separate price field any more
- **Full estimate in the receipt:** the client sees every line, parts and work, without signs. Your earnings are not shown
- **Statistics:** net earnings, expenses and what clients owe you, above the feed and in the report
- Existing orders are converted, the client's total and debt stay the same. In open orders that had expenses but no price yet, the client's total is now the sum of those expenses
- Receipts of existing orders now list the parts at the price you paid, so check a receipt before sending it

## [1.32.2] - 2026-12-16

### Changes

- **Parts are your expenses now:** in a business order you enter the full price for the client and, separately, what you spent on parts. The app shows your earnings. Parts are no longer added to the client's bill and are not in the receipt
- **Report:** your earnings for the period, money received and money spent on parts. The CSV export has expenses and earnings too
- The totals above the feed also show what you spent today
- Orders made in 1.32.1 with a price of work are converted: the client's total and debt stay the same, and the parts become expenses. Orders with parts only are left as they were

## [1.32.1] - 2026-12-16

### New

- **Business chat is simpler, orders only:** type what has to be done and tap send, and an order form opens, like in a tasks chat: parts with prices, price of work, deadline, client. Only the title is required
- **Dictate an order:** tap the microphone, speak, tap the check mark, and the form opens with the title filled in. Speech is recognised on your device; the AI model (about 150 MB) is downloaded once
- **Simpler report:** money received, how much of the closed orders was work and how much parts, and who owes you

### Changes

- The Sale and Expense buttons, the filter row and quick entry are gone. Sales and expenses you already recorded can still be opened and deleted

### Fixes

- **Dictation in chats and tasks:** on Android 11 and newer the app could not find the phone's speech recognition, and errors were not shown
- The voice AI model is downloaded again if the first download was cut off
- Input fields in business chat sheets are visible in the dark theme

## [1.32.0] - 2026-12-16

### New

- **Business chat:** a new chat type for people who sell or repair things. Record sales, orders and expenses as cards, with items, client, payment, debt and photos
- **Quick entry:** type "case 2 x 500 John" or "-3200 displays" and the form opens already filled in; you can also dictate it or start from a photo of a receipt
- **Orders:** numbers, statuses, prepayment, warranty, call the client, a reminder when a finished order was not picked up. Closed orders move to an archive with search and filters, and can be reopened
- **Client receipt** as a picture or PDF (not a fiscal document)
- **Report:** income, expenses and profit for a day, week, month or any period, who owes you, and export to CSV for Excel and Google Sheets
- **Settings → Business notes:** currency (by app language, or ₽ ₴ € $), payment methods, expense categories, order statuses, receipt header and more; every business chat can also be set up on its own
- Photo, video and file captions can be edited
- A task can be sent without a date
- Attachments can be saved to Downloads from the selection menu

### Fixes

- **Photos keep their proportions:** large pictures were squeezed into a square
- **Damaged notes no longer hide the rest:** if one record cannot be read, the others still load and a copy of the original data is kept
- **Restoring a backup can be undone:** your current notes are saved first
- **Restoring from Nextcloud works again**
- **Large backups** with many photos and videos no longer run out of memory
- **Locked chats stay private everywhere:** their text no longer shows in search, tags, agenda, calendar, notifications and home-screen widgets
- **Android 9 and older:** backups and attachments are saved to the public Downloads folder (the app asks for permission once)
- RSS feeds in older text encodings are readable
- Text and icons are easier to read in both themes

## [1.31.0] - 2026-11-16

### Fixes

- **Daily tasks no longer vanish for today:** checking off yesterday's overdue occurrence used to also mark today's as done, so the task disappeared from today. Now only the overdue one is closed and today's task stays open (a short note with "Undo" confirms it). Same for weekly and monthly tasks, in the app, from notifications and from the home-screen widget
- **Today's occurrence is never skipped:** opening the app after a daily task's time no longer moves it straight to tomorrow
- **Postponing a recurring task keeps its time:** "Postpone" on a daily 09:00 task used to shift it to 09:15 forever (or push it into tomorrow near midnight); now only this reminder moves
- **Deleted notes stay deleted after cloud sync:** restoring/merging a backup from another device brought back notes and chats that were already deleted
- **New reminders get the Postpone / Done buttons** right away, not only after the app restarts
- Weekly tasks keep their exact time across daylight-saving changes; "every 31st" no longer skips February 28

- **Checking a task in the home-screen widget silences its reminder:** the deadline alarm (and a postponed one) no longer rings for a task you already ticked off in the widget
- **Kanban:** a recurring task that starts a new round goes back to the first column instead of sitting in "Done" unchecked

### New

- **"Skip this time" for recurring tasks:** in the task menu — the current occurrence is dropped without marking it done, the task moves to the next one (with Undo)
- **Recurring tasks in the calendar:** daily, weekly and monthly tasks now show on every coming day they repeat, not only on the next deadline

## [1.30.6] - 2026-11-10

### Fixes

- **No false crash report when leaving a chat:** closing a chat or the welcome screen without recording a voice note no longer sends a "recorder already disposed" error; it only affected the error reports, not the app

## [1.30.5] - 2026-11-09

### Fixes

- **No false "crash" on a slow or missing connection:** the startup update check used to send an error report when the network timed out; now it just skips quietly and tries again next time

## [1.30.4] - 2026-11-03

### Fixes

- **One tab-order screen instead of two:** the old folder reorder screen is gone; "Tab order" in Settings now lists the built-in tabs and your folders together
- **Folders are managed from the same screen:** tap a folder to rename or recolor it; user folders keep their delete and lock buttons, while built-in tabs only have an on/off switch

## [1.30.3] - 2026-11-03

### New

- **All folder tabs in one place:** Settings → Smart folders now also switches Tags, Upcoming tasks and Calendar on or off, next to the existing Tasks and Notes folders
- **Custom tab order:** the same screen has "Tab order" where you drag every built-in tab and your own folders into the order you want; it stays after restarts

### Fixes

- **Smart-folder switches update immediately:** the toggle sheet was refreshing the Settings page instead of itself, so a switch looked stuck until reopened
- **Folder order stays in sync:** reordering or deleting folders in the folder editor no longer breaks the tab positions

## [1.30.2] - 2026-11-03

### Fixes

- **Calendar and chat list show the task itself, not "0/1":** rows now show the task text (first open item), its priority ("Urgent" / "Important") and, for lists with several items, progress as a small suffix
- **Priority is visible at a glance:** calendar icons and chat previews use the task priority color, matching the dots inside the chat

## [1.30.1] - 2026-11-02

### Fixes

- **Chat rows no longer show a completed task while the chat looks empty:** with "Hide done" enabled the list previewed the hidden task (the old "1/1" bug); opening such a chat now explains that everything is done and offers a "Show completed" button
- **The home-screen widget updates immediately after a notification action:** tapping Done or Postpone now refreshes the widget without opening TN; before, it kept the old checkbox until the app was opened
- **One clear button in Settings → Cache:** it now clears file trash, temporary files and the channel cache together; the extra "Refresh" button and the duplicate channel-cache "Clear" row are gone
- **The channel cache limit now applies right away:** lowering the slider trims the cache immediately, and the limit is still enforced automatically after every RSS refresh

## [1.30.0] - 2026-11-02

### New

- **Calendar for the whole notebook:** a month view in the chat list shows a dot on every day with notes or tasks; tap a day to see its entries and jump straight to any of them
- **Chat sorting:** choose recent activity, name, creation date — or arrange chats by hand and drag them into the order you like
- **Lock a chat or a folder:** the chat menu and the folder editor can lock individual chats or whole folders; unlocking uses your existing app lock and lasts until TN is closed
- **Backup history for Google Drive:** restore not only the latest copy but any older `tn-backup-*` file from your Drive
- **Video messages:** pick a video from the gallery or record one with the camera, then open it with the system player

### Other

- **Five free unlock tries:** the wait after wrong PIN/pattern attempts now starts after the fifth mistake, not the fourth, and the unlock screen keeps its countdown
- **Voice notes are back on the mic button:** tap to dictate a note or task, hold to record a voice message
- **More text follows your language:** voice transcription, agenda hints, sharing, and backup screens no longer fall back to hardcoded Russian or English
- **Forwarded to-do lists are fully independent:** copied tasks get their own subtask ids, so edits in one copy never touch the other
- **Documents show up in chat previews** with their real file name instead of a blank line
- **Documents and videos open through the system file handler,** which fixes Android 7+ where the old file link was blocked; very large text files no longer freeze the app
- **Archived chats respect the selected folder** instead of showing chats from every folder

### Fixes

- **Attachments with dots in folder names** were saved to a broken path and could disappear — the file name is now taken from the file itself
- **New chats created inside Smart Tasks or Smart Notes** were written into a fake folder and vanished from the real folder list
- **Task reminders showed generic text** ("Open Notes and keep going") instead of the task itself, and changed wording after a restart
- **"Cache cleared" always said 0 B** because sizes were read after cleanup instead of before
- **A reminder set for today at an already passed time** was created but never rang; it now moves to the same time tomorrow
- **Restoring an old backup turned on the dark theme** even if you used the light one
- **Daily and weekly recurring tasks could shift by an hour** after daylight-saving changes
- **Documents and videos received through Share** appeared as dead cards and could not be opened
- **The Nextcloud account line showed garbled characters** instead of a separator dot
- **Tapping the mic did nothing** after the voice button was reworked; the dictation panel was unreachable
- **Crash risk after closing a screen during copy, share or playback** — background actions now check that the screen is still open
- **Switching off the app lock now also removes chat and folder locks,** so a locked chat can never trap you without a way in

## [1.29.8] - 2026-10-19

### New

- **Brute-force protection for the app lock:** after 5 wrong PIN or pattern tries the unlock screen waits 30 seconds, doubling up to 32 minutes, with a live countdown; the wait survives an app restart
- **Stronger code storage:** PINs and patterns are stored as a slow salted hash instead of a single fast one, and existing codes upgrade automatically on the next unlock
- **Lock-screen privacy:** screen recording and screenshots can no longer capture the unlock UI or PIN-pad taps

### Fixes

- **Automatic Android backups actually save:** backups now go to Downloads through the system MediaStore (direct writes were blocked on Android 10+), the folder label shows Downloads (default), and only the newest 3 copies are kept
- **Recurring reminders keep their chain:** marking a missed reminder Done from the notification now creates the next occurrence immediately and schedules its alarm instead of waiting for midnight with the app open
- **Notification buttons work:** Postpone and Done were silently dropped in the background (missing Android receiver), and Postpone now restores the real title, text and buttons
- **Safer backup and restore:** encrypted cloud restores ask for the password on a fresh device, a failed encryption no longer falls back to an unencrypted ZIP, and archive entries cannot escape the media folder
- **Reminders and RSS:** the chat menu's Remind action is back, two different tasks due at the same minute both alert, RSS dates with numeric time zones parse, and duplicate articles no longer appear
- **Updates and privacy:** the download dialog no longer sticks at 100% or after dismissal, crash reports no longer include note text snippets, and Google Drive is no longer labelled Nextcloud
- **Lock settings take effect immediately** when toggled in Settings, and the unlock screen offers a method switcher when several methods are enabled

## [1.29.6] - 2026-09-26

- **Google Drive sign-in fixed:** the OAuth client secret is now actually sent when the code is exchanged for tokens — CI passed it to every build but the app discarded it, so keys of type “Web application” failed with “invalid_request”
- **Clearer Drive errors:** a failed sign-in now shows Google’s own description of the problem, not just the error code

## [1.29.5] - 2026-09-26

- **Google Drive sign-in:** a successful sign-in is no longer discarded when the browser sends a stray request (favicon) to the redirect address, the redirect is bound to the same loopback address it advertises, and a failure now names its real reason instead of a bare “Google Drive did not respond”

## [1.29.4] - 2026-09-26

- **Move banner closes itself:** the “Moved to …” confirmation now disappears on its own after 5 seconds with a countdown ring, instead of stacking over the message field and covering it

## [1.29.3] - 2026-09-26

- **Kanban widget no longer duplicates columns:** columns used to be appended on every refresh, so the board grew from 3 to 6, 9, 12 and more; each update now replaces the visible columns

## [1.29.2] - 2026-09-26

- **Single-board widget:** the Kanban widget now shows exactly one selected board, with duplicate columns removed and at most three visible columns
- **Simpler card moves:** drag-and-drop is removed; the larger “…” button opens the move sheet with every column
- **Undo for deletion:** deleting a Kanban column now shows the same auto-dismissing “Deleted · Undo” banner used elsewhere

## [1.29.0] - 2026-09-25

- **Kanban moves:** cards can move forward with a swipe or directly to any column with the drag handle; deadlines, recurring tasks, alarms and Undo stay in sync
- **Kanban widget redesign:** a wide board shows three columns, a narrow widget switches one column at a time, and all card types show their deadline without completion checkboxes
- **Board selection:** Settings → Widget settings now connects the Kanban widget to a specific board or all available boards
- **Project documentation:** backup encryption, network behavior, developer setup, widget behavior and current limitations are described accurately

## [1.29.0-beta.6] - 2026-09-25

- **Kanban widget board selection:** choose a specific Kanban board or all boards in Settings → Widget settings; the widget gear opens the settings directly
- **Reliable selection:** the chosen board immediately filters cards and the task count, resets safely if the chat is removed, and is preserved in app backups

## [1.29.0-beta.5] - 2026-09-25

- **Release reliability:** CI now reports analyzer errors without blocking on the project's existing informational notices
- **Safer backups and sync:** cloud restores now bring back media as well as notes, rebuild reminders, and avoid letting an older backup overwrite newer chat metadata
- **Reliable reminders:** per-chat notification switches now apply to scheduled alarms; completed, trashed and recurring tasks no longer leave stale notifications
- **App lock privacy:** the notes screen stays hidden until the lock setting is loaded
- **Android widgets and sharing:** tasks respect the trash and subtask hierarchy, checkbox actions cascade correctly, and shared files/deep links wait for the app to be ready
- **Updates and RSS:** beta releases compare correctly, RSS image cleanup no longer duplicates channel notes, and the cache limit is applied
- **Stability:** collected task chats no longer allow destructive actions to remove media from their source chats

## [1.29.0-beta.4] - 2026-09-25

- **Safer backups and sync:** cloud restores now bring back media as well as notes, rebuild reminders, and avoid letting an older backup overwrite newer chat metadata
- **Reliable reminders:** per-chat notification switches now apply to scheduled alarms; completed, trashed and recurring tasks no longer leave stale notifications
- **App lock privacy:** the notes screen stays hidden until the lock setting is loaded
- **Android widgets and sharing:** tasks respect the trash and subtask hierarchy, checkbox actions cascade correctly, and shared files/deep links wait for the app to be ready
- **Updates and RSS:** beta releases compare correctly, RSS image cleanup no longer duplicates channel notes, and the cache limit is applied
- **Stability:** collected task chats no longer allow destructive actions to remove media from their source chats

## [1.29.0-beta.3] - 2026-09-16

- **Kanban icon:** board-columns glyph instead of the notebook (chat type emoji + widget header)
- **Shortcuts:** long-press actions now use distinct emoji icons (memo = quick note, calendar = agenda)
- **Kanban demo:** board widget verified on-device with live cards

## [1.29.0-beta.2] - 2026-09-16

- **Second home-screen widget (Kanban):** undone todos from kanban chats, grouped by board column — check off cards right on the widget, tap a row to jump to the card; refreshes together with the day widget (toggle, midnight, save)
- **Shortcuts:** long-press app icon actions finally have distinct icons (plus = quick note, check = agenda) — the dynamic shortcuts reused the launcher icon for both
- **Docs:** README rewritten as a user guide with screenshots (`doc/screen`, English UI)

## [1.29.0-beta.1] - 2026-09-16

- **Kanban chats (beta):** new chat type with columns (Idea / In progress / Done by default) — tabs with counters above the messages, swipe a card right to push it forward, long-press send creates a checklist card, tap a card's column badge or "…" to move it anywhere
- **Done auto-check:** moving a todo card into the last column checks every item (alarms stop); moving it back out unchecks them; Undo restores the exact checkmarks
- **Custom columns:** rename / add / delete columns from the chat menu (⋮ → Columns) or by long-pressing a tab; deleting a column moves its cards to the first remaining one; old backups without columns open on defaults
- **Everywhere else just works:** kanban todos appear in Agenda and the home-screen widget, forward into kanban lands in the first column (forward out clears it), scheduled dates stay editable from the timestamp or the card menu

## [1.28.5] - 2026-09-13

- **Bugsink-driven patch:** fixed undo-toast crash (two animation controllers on a single-ticker provider) and one more hidden ListTile ink case (chat edit screen switch). So 3 issues total, all covered by regression tests now

## [1.28.4] - 2026-09-09

- **Bugsink-driven patch:** fixed Zone mismatch crash (binding was initialized outside `runZonedGuarded` — everything now starts inside the guarded zone) and invisible ListTile ink splashes (tags/folders/lock-settings/about tiles now sit on their own Material instead of under a colored box)

## [1.28.3] - 2026-09-09

- **Notifications:** Done/Postpone taps now refresh the open chat (the action edited storage behind the live model's back, so the task looked unchecked — `onNotificationAction` pulls changes in and rebuilds alarms)

## [1.28.2] - 2026-09-09

- **Notifications:** plain reminders ("Remind about") now also get localized Postpone/Done buttons on rebuild (were falling back to English)

## [1.28.1] - 2026-09-09

- **Voice waves actually render:** fixed `Stack` collapsing the waveform to zero width (`Size(0, 30)` → `186×34` measured); taller rounded bars, theme-aware color, glowing play button
- **Calendar/deep-link jump:** long-press day dots and widget taps now reach far unbuilt rows via measured-offset stepping instead of silently doing nothing

## [1.28.0] - 2026-09-08

- **Day calendar:** long-press any date pill in a chat → month calendar with dots on days that have (visible) notes; tap a dotted day to jump straight to it with highlight. Honors hidden tasks (hidden notes leave no dots)
- **Notifications:** `+10 min / +1 h` replaced by `Postpone` (+24h) and `Done` (marks the task done / drops the reminder right from the notification, silent background actions, Android + Windows toast). Old armed alarms keep working
- **Voice messages:** Telegram-style bubble — round play button, waves with scrub, `mm:ss, size` under the waves; recordings now store file size
- **Fix:** January month name was garbage in ru/uk/de/es/fr (`month_1` held packed data) — now proper names

## [1.27.18] - 2026-09-06

- **Widget:** bigger task checkbox (`22dp → 30dp` + padding) — easier to hit with a finger, no more misses

## [1.27.17] - 2026-09-06

- **Preset audit:** checked once/daily/weekdays/custom-days/monthly + delete/restore/edit. Found & fixed: monthly reset waited for the exact due instant instead of 00:00 (now calendar-day like the rest, Dart + Kotlin + test); task item add/delete no longer leaves stale alarms (`_showTaskItemSheet` rebuilds alarms); delete/restore and time-edit paths verified already correct (cancel/reschedule in place)

## [1.27.16] - 2026-09-06

- **Done tasks stay silent:** fixed notification firing after checking a weekday task. Root cause chain: toggle re-armed the alarm for the just-completed instance (past due fires instantly), `rescheduleAlarms`/Windows engine never skipped done todos, agenda toggle left stale alarms. Now: new `Entry.isDone` gate in `rescheduleAlarms` + `collectDue`, toggle cancels the alarm when fully done (chat + agenda), past-due scheduling guarded, resume always rebuilds alarms (also drops widget-toggled stale ones); rollover skips trashed chats

## [1.27.15] - 2026-09-05

- **Weekday tasks can be checked again:** fixed regression from 1.27.13 where marking today's future task instantly unchecked itself (`rollover` same-day reset fired right after toggle). Same-day now always stays checked (Dart + Kotlin); `snap` always lands on today like daily — no day is ever skipped, including weekend completions

## [1.27.14] - 2026-09-04

- **Anonymous crash reports:** new Bugsink integration (`sentry` SDK, DSN `wrebug.bugsink.com`) — sends only errors + stack traces + app version + OS, no chats or personal data (`user` stripped in `beforeSend`, no tracing). Opt-out switch in Settings → About + on the Welcome screen (on by default); `AppLog.error`, `FlutterError` and zoned errors all forward when enabled

## [1.27.13] - 2026-09-03

- **Recurring weekdays fix:** Mon–Fri tasks now reset at 00:00 like daily (was: checked yesterday never reappeared today). `rolloverRecurringTasks`/`snapCompletedRecurring` (Dart + `Recurrence.kt`/`ToggleReceiver.kt`) use calendar-day semantics per selected weekday: Mon done → Tue 00:01 fresh Tue undone; overdue Mon checked Tue snaps to Tue (not Wed); weekend holds checkmark until Mon. Midnight widget alarm + app-resume rollover included
- **Code review:** widget uncheck now refreshes silently (was: no `updateAll` on uncheck, stale checkbox); app calls `rolloverRecurring` on every resume (was: only on external widget writes, missed overnight reset when app stayed open)

## [1.27.12] - 2026-08-31

- **Samsung fingerprint:** fixed OneUI — `biometricsEnrolled` now checks `canCheckBiometrics` + `getAvailableBiometrics` + `isDeviceSupported` (Samsung returns empty list for `BIOMETRIC_WEAK`), `verifyAny`/`unlockBiometrics` now 3-step cascade (`biometricOnly:false` → `true` → `true` + `useErrorDialogs:false`/`sensitiveTransaction:false` with 150ms delays), `LockScreen` prioritizes `biometric` over `pattern/pin` and auto-prompts `550ms` even when code is also enabled; `AndroidManifest` added `USE_FINGERPRINT`

## [1.27.11] - 2026-08-31

- **Voice waveform:** fixed invisible waves — `restColor` `textFaint .45 → white .55` for contrast, `progress` now `playing && totalMs>0` only for active message, synthetic fallback `isEmpty → List.generate 40 [18,28,42,60...]` always visible; scrub via `onTapDown`/`onHorizontalDragUpdate` `seekFromDx` already works to see quiet vs loud
- **Voice → Task:** `As task` now shows `showScheduleSheet` (time & importance) before creating, as before sending a task — `dueAt/recurrence/priority` from `sched`, then `Entry` + `_scheduleEntryReminder` (last fix today)

## [1.27.10] - 2026-08-31

- **Voice waveform:** fixed `progress` to `playing && totalMs>0` — now only the playing message's bars move, not all; thumb `playing && totalMs>0` only for active; scrub via `onTapDown`/`onHorizontalDragUpdate` `seekFromDx` already works to understand quiet vs loud and drag
- **Transcription UI:** removed `Ещё раз` (unlikely AI will parse differently); kept `Расшифровать` → `AI transcribing locally...` preview + `Copy` + `As task/note`
- **Voice → Task:** `As task` now shows `showScheduleSheet` (time & importance) before creating, as before sending a task — `dueAt/recurrence/priority` from `sched`, then `Entry` + `_scheduleEntryReminder`, `As note` still direct

## [1.27.9] - 2026-08-31

- **Voice AI:** fixed `voice_ai.dart:78` compilation error (`onProgress` outside `transcribe` call after `tiny→base` + `auto` refactor) — restored `final res = await _controller.transcribe(model: base, ... onProgress: onProgress)` — CI `90 passed, 3 failed` (`Failed to load widget_test.dart`) → `108 passed`, `android` now `success` again

## [1.27.8] - 2026-08-31

- **Voice AI:** `base` now auto-detects `ru/uk/en/de/es/fr` via `lang: 'auto'` (was forced to app language `whisperLangFor`, so Ukrainian/English spoken with Russian app was mis-recognized as Russian). Now understands any language — `base` multilingual 99 langs, first download ~150MB then offline. Fix for "only Russian" report
- **Changelog:** translated `1.27.1-1.27.7` Russian entries to English per header `English only`; `1.27.7` after `1.26.0` is not strange — `1.27.0` minor for voice AI feature, `1.27.1-1.27.7` patches, `1.26.x` remains

## [1.27.7] - 2026-08-31

- **Voice AI:** `tiny` → `base` (~150MB) — more accurate on noise/accent, still fast vs `small` 300MB; compromise "don't want much space, let's take base" — model downloads once `VoiceAi.ensureModelDownloaded()` `base`, then offline `whisperLangFor`

## [1.27.6] - 2026-08-31

- **Widget title:** period-aware header — `Today` / `Upcoming` (instead of static `Tasks`/`Задачи`). `TnDayWidgetProvider.widgetTitleForPeriod()` reads `tn-daywidget-period` + `tn-widget-lang`; `buildViews` uses dynamic `title` not `Ws.title`; preview in `widget_settings_screen` now shows `widget_title_today/upcoming` + `i18n` keys for 6 languages
- **Widget → message:** tap on text now opens directly to that message with highlight frame (like `Upcoming` agenda) — `TnDayWidgetService` `openFill` now includes `entryId` for `dr_root/dr_title/dr_subs/dr_meta`, `ToggleReceiver` forwards `open_entry`, `MainActivity.PendingOpenChat` holds `chatId+entryId` Map, `WidgetBridge` handles `Map`/`String` and `takePendingOpenChat()` returns `Map`, `main.dart` pushes `ChatScreen(chatId, scrollToEntryId, highlightEntryId)`

## [1.27.5] - 2026-08-31

- **Voice AI fix:** `whisper_ggml` now truly built-in and on-device — added `VoiceAi.isModelReady()/ensureModelDownloaded()` (`getPath` + `downloadModel` `tiny ~75MB`), shows `Downloading AI model ~75MB — internet needed once` then `Model ready — transcribing locally`, then offline; fixed `unavailable` (was system `speech_to_text`), improved `debugPrint`/`try/catch`, `cancel` no-op

## [1.27.4] - 2026-08-31

- **Build fix:** CI `Install NDK 29 for whisper_ggml` — now installs both `29.0.13113456` (required by `whisper_ggml` plugin) + `29.0.14206865` (app) via `$ANDROID_SDK_ROOT/cmdline-tools/latest/bin/sdkmanager` + `yes | --licenses` before/after, fixes `FAILURE License not accepted` on `v1.27.2/v1.27.3` (`ndk;29.0.13113456`). Windows already `success`, android now too

## [1.27.3] - 2026-08-31

- **Build fix:** `ndkVersion 29.0.14206865` (stable) + CI `Install NDK 29` step (`sdkmanager --install ndk;29.0.14206865`, `yes | sdkmanager --licenses`) — fixes `Build APKs` `FAILURE License not accepted` on `v1.27.2` (`29.0.13113456 rc1` → stable). Both NDKs installed locally, build `130.7MB` success `140s`

## [1.27.2] - 2026-08-31

- **Build:** `android/app/build.gradle.kts:32` `ndkVersion 29.0.13113456` for `whisper_ggml` (was `flutter.ndkVersion 27`), fixes `LICENSE not accepted` / `NDK 29 required` on CI and locally; APK grew `65.7MB → 130.7MB` due to `whisper.cpp` native libs, still offline

## [1.27.1] - 2026-08-31

- **Voice AI fix:** moved ✨ button from composer to voice bubble — `Transcribe` directly on message; now always available (local `whisper_ggml` tiny, offline, `ru/en/uk/de/es/fr`), not system `unavailable`. Shows `LinearProgress` + `AI transcribing locally...`, preview, `Copy` and `As task/note` (saves to current chat). Model downloads once and caches, then offline. Composer button removed

## [1.27.0] - 2026-08-31

- **Todo editor:** simplified per user feedback — now 2 clear menus: (1) tasks & subtasks only (input + list with `↳` subtasks, `✓` toggle, `×` delete) and (2) time & importance (tap `Изменить время` → existing date/time & priority sheet). Importance chips removed from the first sheet — priority lives only in the time sheet, as requested
- **Voice AI (NEW, local):** on-device speech-to-text (no internet) — tap ✨ in composer, dictate, see live transcription `↳ sub` preview, `Готово` saves as Task (in Tasks chats) or Note (in Notes chats). Uses `speech_to_text` with `onDevice:true`, `locale` from app language (`ru_RU/uk_UA/de_DE/es_ES/fr_FR/en_US`), 30s `listenFor` / 3s `pauseFor`, shows local badge. Audio messages stay; transcription is additional — can be extended to Vosk/Whisper file mode later

## [1.26.4] - 2026-08-31

- **Todo editor:** reworked "Изменить список" from small dialog to full bottom sheet — header with clock (tap → date/time & repeat sheet) and importance chips (Normal/Important/Urgent) + task list with colored priority dots (tap to cycle), inline subtasks and quick delete; each row shows `↳` for children and `∙` priority color, time can be set/cleared from the top menu
- **Widget:** subtasks now stay together inside one task — parent row shows `↳ sub • sub +N` preview (up to 3 names + counter) under the title, instead of separate rows or hidden "+N"

## [1.26.3] - 2026-08-31

- **Widget:** removed `+` quick-add button (use long-press app icon → Quick note); tasks now grouped by priority (Urgent / Important / Normal) with overdue on top, instead of time buckets
- **Widget:** sorting is now priority-first (Urgent above Important above Normal, overdue first within each group, then by nearest deadline)

## [1.26.2] - 2026-08-28

- **Folders:** Smart folder now as submenu under New folder (tap → sheet with smart toggles), cache moved
- **Settings:** Cache & Trash moved to bottom (below Security, above About)
- **Widget:** header attached to window (no floating gap, larger hitboxes), corners fixed (no inset gap on sides)

## [1.26.1] - 2026-08-28

- **Widget:** one task per entry (subtasks aggregated as "+N"), parent cannot be checked until subtasks done
- **Widget header:** attached to window (no floating gap), larger +/gear hitboxes (32dp) for reliable taps
- **Shortcuts:** long-press app icon now shows Quick note and Upcoming tasks (dynamic ShortcutManager)
- **Updater:** picks APK matching installed variant (arm64 vs universal) — no more downgrade on auto-update
- **Composer:** single outline, full-width `lg` radius — no double blue corners
- **Potato PC:** `tool/potato_retry.dart` with 3× retry and culprit reporting

## [1.26.0] - 2026-08-28

- **Cache:** RSS and trash/media merged into one "Cache & Trash" card with auto-clean info (trash + temp cleared every 48h) and live size
- **Widget:** header attached to window (no floating pill) with larger +/gear hitboxes; one task per entry (subtasks aggregated as "+N"); parent cannot be completed until subtasks done; resize smooth (targetCell 3×3, updatePeriod 0); always sort by time (newest first), period filter fixed ("Today" shows only today)
- **Voice:** waveform is now the scrub bar — drag the waves to seek, thumb follows progress (old recordings show synthetic waves)
- **Chat composer:** single outline (no double blue corners), full-width with larger radius
- **App Shortcuts:** long-press app icon → Quick note and Upcoming tasks
- **Updater:** auto-update picks APK matching installed variant (universal vs arm64/x86_64) to avoid downgrade
- **Smart folders:** moved under its own "Smart folders" tab for future extensibility
- **Potato PC:** `tool/potato_retry.dart` — auto-kills hung builds and retries 3×, reports culprit script

## [1.25.0] - 2026-08-28

- **Widget:** priority sorting — tasks sort by importance (Urgent/Important/Normal) then by time; new sort switch in widget settings (priority vs time)
- **Chat composer:** input field stretched to full width with larger corners, better use of horizontal space
- **Voice:** redesigned recording panel (Telegram-style with lock/cancel hints) and scrubbing — drag the waveform to seek, thumb follows progress
- **Smart folders:** auto folders "Tasks" and "Notes" (all chats by type) — toggle in Settings → Folders
- **Drafts:** chat list now shows "Draft: ..." instead of last message when you have unsent text
- **Widget hot add:** `+` next to gear — quick task — pick a Tasks chat and the todo editor opens immediately
- **Tasks long-press:** draft text you already typed is now prefilled as the first todo item
- **Bug fixes:** widget/agenda tap now opens the chat for editing (text tap → chat, checkbox → toggle); lock screen no longer shows ghost pattern after disable; fresh install no longer restores old Google backup (allowBackup disabled); Settings shows cache weight (media/trash/temp) and one-tap trash clear

## [1.24.0] - 2026-08-28

- **Flatter, cleaner UI:** removed card shadows and soft-faded tints, tightened section spacing and empty states, reduced input-field rounding — a more compact, Telegram-style look
- **Android widget:** the task list now scrolls, so it can show many more tasks (20-row limit lifted — every undone task is reachable)

## [1.23.2] - 2026-08-28

- Rebaked the 1.23.1 release with the official signing key so existing installs update cleanly (previous build used a different key)

## [1.23.1] - 2026-08-28

- Fix: updating from beta `1.23.0-beta.*` to stable `1.23.0` inside the app now works (version compare treated `1.23.0-beta` == `1.23.0` — fixed to treat stable as newer)
- Fix: dynamic color toggle removed (was non-functional)
- Fix: composer input field radius `pill → lg` (less rounded)
- Fix: backup screen redesign — sliders now `SliderTheme thumb9/track4/overlay20/valueIndicator always` with pill badges & icons, cards `TNRadii.md + shadow`, sections unified
- Fix: missing translations added (`overdue/deselect/filter_week` for 6 languages) — agenda filters & selection bar now fully localized

## [1.23.0] - 2026-08-28

- **Search 2.0:** highlighted query (accent pill), empty state with illustration + clear CTA, chip focus rings
- **Swipe actions:** chats dismissible — swipe right → pin, left → archive with Snackbar undo + haptics; selection bar now has select-all toggle
- **Composer:** hashtag autocomplete (type # + overlay of top 8 tags), tonal bar with divider
- **Android:** portrait lock removed (landscape/tablet ready), edge-to-edge behind system bars (Android 15), WindowInsets handling
- **Agenda:** filter chips (All/Overdue/Today/Week/High), priority dots, empty state illustration, pulls from unified card spec
- **Batch:** select-all in chat list, batch export ready
- **Backup redesign:** sliders fixed — `SliderTheme` with `thumb 9 / track 4 / overlay 20`, value indicator always, pill value badges with icons, card `TNRadii.md + border + shadow`; section `4/20/4/8` unified

## [1.22.0] - 2026-08-28

- **Design ecosystem:** unified UI tokens — one radius/spacing/typography scale, single card/surface spec, consistent bubbles/composer/search across every screen (promoted from beta)
- Light & dark palettes refreshed: better contrast for secondary text, subtle card shadows on light theme, softer chat background
- List: new empty states with illustration + CTA, pill-shaped folder chips with ink, archive header as card, extended FAB with label, improved selection bar
- Chats: all bubbles share one decoration + shadow, condensed due pill with warning icon when overdue, pinned badge on accent, composer as tonal bar with dividers
- Widgets & secondary screens (Agenda/Trash/Settings) now use the same card + section spec as the main list
- Theme: Material 3 AppBar/Card/Chip/Input themes wired, predictive-back transitions on Android
- Task chats: **tap** send → schedule sheet (due time + priority), **long-press** send → todo group editor (parent + subtasks at once)

## [1.21.1] - 2026-08-27

- Task chats: pressing the send button now opens the schedule sheet, where you can pick the task priority (Normal / Important / Urgent) right below the time presets — so every task typed in the chat gets its importance

## [1.21.0] - 2026-08-27

- Task importance: each task now has a priority profile (Normal / Important / Urgent) — pick it when creating or editing a task, a small colored dot marks it in the chat
- Home-screen widget now groups tasks into Overdue / Today / Tomorrow / Later sections
- Home-screen widget task rows get a subtle colored frame matching their importance
- Welcome screen now asks for microphone permission so voice notes work right away

## [1.20.3] - 2026-08-27

- Fix: existing pattern/PIN lock settings now migrate correctly after update (no more lockout)
- Fix: Windows snooze from toast notifications now works
- Fix: memory leak from gesture recognizers in message links
- Fix: audio progress bar no longer shows wrong duration when switching tracks
- Fix: task completion sound now uses notification volume (not media)
- Fix: biometric failure in lock settings now falls back to code prompt

- Fix: pinned messages no longer move to the top — they stay in their original position with a pin icon

## [1.20.1] - 2026-08-26

- Fix: setting a PIN code no longer breaks the pattern lock — secrets are now stored per method
- Removing a code method now properly clears its stored secret
- "Pin" action is now available in the selection mode menu (long-press a message → menu → Pin) for mobile users

## [1.20.0] - 2026-08-26

- Pin messages: long-press or right-click a message to pin it; pinned messages float to the top of the chat with a banner that shows the count, tap to jump to any pinned message or unpin it from the list
- Pin icon now appears on pinned message bubbles so they're easy to spot
- Drafts: unsent text is now saved automatically per chat and restored when you return; drafts clear on send
- Enter key now inserts a newline instead of sending the message (Telegram-style)
- Long-press send with date picker now only works in task chats (was also triggering in notes)
- Settings lock subtitle correctly shows "Multiple methods" when more than one method is enabled

## [1.19.0] - 2026-08-26

- Multi-lock: you can now enable several unlock methods at once (biometrics + pattern + PIN); the lock screen shows all active methods with a switcher, and settings use checkboxes so each method is configured independently
- Backward-compatible: existing single-method lock settings migrate automatically

## [1.18.1] - 2026-08-26

- Fix: "What's new" changelog dialog was invisible when app lock was enabled — it now appears after the lock gate opens for the first time

## [1.18.0] - 2026-08-26

- Samsung biometrics fix: combined prompt (biometric + device credential) is now tried first; the previous two-step cascade broke on OneUI; added a short delay before auto-prompt and cancel-on-dispose so the sheet never lingers
- "What's New" dialog is no longer blocked by the lock screen — it appears above the lock gate so users see the changelog immediately after an update
- Widget text tap now opens the relevant chat; only the checkbox toggles the task (previously the entire row was a toggle)
- Long-press send now works in note chats too — creates a timed text entry that fires a notification at the chosen date/time but does NOT appear in the widget (tasks only)
- Time presets in the schedule sheet: 07:00 / 09:00 / 12:00 / 13:00 / 15:00 / 17:00 / 19:00 / 21:00
- Widget folder chips now scroll horizontally with a mouse on Windows
- "New folder" chip removed from the list screen tab bar (it stays in Settings)

## [1.17.0] - 2026-08-26

- Widget period rework: "All tasks" removed, "Week" replaced by "Upcoming" (overdue + today + tomorrow + day after tomorrow); legacy saved values migrate automatically
- The widget now follows the IN-APP language instead of the system one (fixed English widget after changing the app language)
- Trash screen: retention buttons replaced with a slider in the shared style (1 / 7 / 30 days / forever)
- RSS cache-size slider restyled to match the other sliders
- "New folder" in Settings now opens the name + color dialog (color was impossible to pick from there)
- Time picker switched to numeric input mode — the round dial mis-taps on Samsung skins; bottom sheets respect the gesture-nav bar
- About screen: version constant is now covered by a test against pubspec (it had silently stuck at 1.16.2 for three releases — fixed)

## [1.16.5] - 2026-08-26

- Fixed inverted chat order — new messages appear at the BOTTOM again, old ones stack upward (a builder-index regression from the lazy-list change)
- The scroll controller is now actually attached, so opening a chat and sending pins the view to the newest message
- Removed the yellow underlines on the lock screen (it was drawn without a Material ancestor, so Flutter painted its debug fallback text style)

## [1.16.4] - 2026-08-26

- One permanent release signing key generated and wired everywhere (local builds via android/key.properties, CI via updated secrets) — daily reinstalls caused by mismatched debug/local signatures are over
- NOTE: updating from ≤ 1.16.3 requires ONE final uninstall + fresh install because the signing identity changes this single time; every later update installs cleanly on top

## [1.16.3] - 2026-08-26

- Lock entry in Settings renamed to "Lock" with a padlock icon; the on/off switch inside is now labeled "Lock" too (method selection unchanged below it)
- Redesigned lock screen: gradient background, app logo with accent glow, frosted input card
- Chats: auto-scroll to the bottom when opening a chat and after sending, so new messages always appear from the bottom edge
- About screen now actually shows the app icon (asset was missing from the bundle)

## [1.16.2] - 2026-08-26

- App lock: cascaded verification — biometrics first, then device PIN/pattern fallback; a failed fingerprint can no longer make the lock impossible to remove
- New "About" section at the bottom of Settings: version, tagline, in-app changelog, manual "Check for updates" and ko-fi link

## [1.16.1] - 2026-08-26

- Fixed garbled Russian/Ukrainian (and some German/Spanish/French) interface strings introduced in recent releases — all translations verified against a new audit script and regression tests
- Redesigned "Deleted · Undo" as an in-app pill with a circular 5-second countdown ring — it no longer lingers on screen indefinitely

## [1.16.0] - 2026-08-26

- App lock reworked into its own sub-screen with three methods: biometrics, in-app pattern and in-app PIN code
- Re-lock timing setting: keep the app unlocked immediately / 5 minutes / 10 minutes after unlocking
- Fixed a long-standing bug: daily tasks now reset exactly at midnight, not at their execution time — checked off yesterday means a fresh instance this morning in the widget too
- Completing an overdue daily task on the next day now hands over to the CURRENT day at midnight instead of skipping it

## [1.15.2] - 2026-08-26

- Fixed: "package corrupted" during in-app updates — local builds are now signed with the same key as published releases (one signature everywhere)
- Hardened installer: APK integrity verified before install, clear error messages instead of silent resets, reinstall hint on signing-key mismatch

## [1.15.1] - 2026-08-26

- Fixed: the "What's new" dialog now gets its text from this file — CI releases have proper notes again
- More reliable APK updates: only .apk assets are considered for download

## [1.15.0] - 2026-08-26

- Password-encrypted backups (AES-256-GCM): local copies, Google Drive and Nextcloud
- Biometric app lock: fingerprint / face / device PIN on start and resume
- Undo for deleted entries — an "Undo" snackbar instead of confirmation dialogs
- Snooze reminders (+10 min / +1 hour) right from the notification
- Tag manager and an agenda screen for upcoming tasks
- Pinned entries at the top of chats; "#tag" search; Markdown chat export

## [1.14.0] - 2026-08-26

- Redesigned tasks widget: header with a counter, card-style rows, red overdue dot
- Widget check-off sound now plays on the notification stream (no longer interrupts music)
- Windows: reminders arrive as own Telegram-style toast with snooze buttons
- Forwarding no longer drops recurrence rules; media files are copied on forward
- Cloud restore merges data by updatedAt instead of wiping the device
- Faster chats, SHA-256 verified APK updates, PKCE for Google Drive
