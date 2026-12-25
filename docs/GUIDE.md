# User guide

**English** · [Русский](GUIDE.ru.md)

Some screenshots are older than the current version and do not show every chat type.

## Chat list

Everything starts here. Each chat shows its icon, name, last message and time. Above the list are the search and the tabs: all chats, tasks, notes, tags and upcoming tasks.

<img src="../doc/screen/02_chats_empty.png" width="230" alt="Empty chat list"> <img src="../doc/screen/08_chat_list.png" width="230" alt="Chat list with filters"> <img src="../doc/screen/03_new_chat.png" width="230" alt="Creating a chat">

To create a chat, tap the ✎ button and choose a name, type, icon and color.

| Type | What it is for |
|---|---|
| **Notes** | Text, dictation, photos and files |
| **Tasks** | Tasks with checkboxes, deadlines and repeats |
| **RSS channel** | A read-only feed, new posts arrive as messages |
| **Kanban** | A board with columns |
| **Business** | Repair and service orders |

## Notes

Hashtags in the text are highlighted and collected under the message. Long-press a message to select one or several. From the ⋮ menu you can edit, pin, copy, forward, share or delete them.

A deleted note can be brought back: for about 5 seconds an **Undo** button is shown at the bottom.

<img src="../doc/screen/04_chat_notes.png" width="230" alt="Notes chat with a hashtag"> <img src="../doc/screen/06_selection_menu.png" width="230" alt="Message actions menu"> <img src="../doc/screen/07_undo.png" width="230" alt="Undoing a deletion">

## Dictation

Tap the microphone, speak and tap the check mark, or hold it, speak and let go. In notes and Kanban the text waits in the input field, in tasks and business chats the form opens. One recording can last up to 3 minutes. Only the text is saved, not the recording.

TN expects the language of the app. To dictate in another one, open **Settings** and choose **Dictation language**: 73 are available, each group is downloaded once, about 40 MB.

## Tasks and reminders

In a tasks chat the send button opens the **Date, time & repeat** sheet:

- **Time:** presets from 07:00 to 21:00 or your own.
- **Repeat:** once, every day, on weekdays, on chosen days or monthly.
- **Priority:** normal, important or urgent.
- **No date:** a task can be sent without a deadline.

Long-press the send button to enter a list with several items and sub-items at once.

<img src="../doc/screen/09_schedule.png" width="230" alt="Date, time, repeat and priority"> <img src="../doc/screen/10_chat_tasks.png" width="230" alt="Tasks chat with a deadline">

Overdue tasks are highlighted. A notification has two buttons: **Postpone** moves the reminder by 24 hours, **Done** closes the task. Tasks that are done never ring. One round of a repeating task can be dropped with **Skip this time**.

## Search and tags

Search covers all chats, notes, tags and checklist items. Tap a result to open the chat at that message.

<img src="../doc/screen/11_search.png" width="230" alt="Searching chats and notes">

## Kanban

A new board has three columns: Idea, In progress and Done. You can rename, add and delete columns in ⋮ → **Columns** or by long-pressing a tab. The cards of a deleted column move to the first one that is left.

- **Move a card:** swipe it right to send it to the next column, or tap **…** to choose any column.
- **Add a card:** tap send for a text card, long-press it for a checklist with a deadline.
- **Finish a card:** in the last column all its items are checked and reminders stop. If you move the card back, the items are unchecked.

Kanban tasks also appear in the list of upcoming tasks. A message forwarded to a board lands in the first column.

## Business chat

For those who repair things or work to order. Type or dictate what has to be done and tap send: the order form opens.

- **Parts and work.** A line with a minus is what you spent, with a plus what you earned. The app adds up the client's price and your earnings.
- **Costs at your own expense.** The client does not see such a line in the receipt, and it lowers your earnings.
- **Orders.** Number, status, prepayment, warranty and reminder. Closed orders move to an archive with search.
- **Receipt.** A picture or PDF with all parts and work. It is not a fiscal document.
- **Report.** Net earnings, expenses and debts for a day, week, month or any period, with export to CSV.

Currency, payment methods, statuses and the receipt header are in **Settings** → **Business notes**. Each chat can also have its own.

## Folders, upcoming tasks and archive

- **Folders:** your own sets of chats with a name and color. The smart **Tasks** and **Notes** folders fill themselves.
- **Upcoming tasks:** everything with a deadline, grouped by day.
- **Calendar:** notes and tasks by date, including future repeats.
- **Archive:** hides chats you do not need right now.
- **Trash:** keeps deleted chats for 7 days by default. The period can be changed.

## Widgets and shortcuts

These work on Android only.

- **Tasks widget:** open tasks from all chats, for today or upcoming. Checkboxes work right in the widget.
- **Kanban widget:** one board, up to three columns, view only. Tap a card to open it in the app.
- **Shortcuts:** long-press the TN icon to write a quick note or open the upcoming tasks.

Transparency, font size and the board are in **Settings** → **Widget settings**.

## Backups

Open **Settings** → **Backups & cloud**.

| Where | How it works |
|---|---|
| Folder | By hand or every 1, 3, 5 or 7 days. The last 1, 3 or 5 copies are kept |
| Google Drive, Nextcloud | Uploaded when you press the button |

One archive holds the notes, media and widget settings. If you set a password, local and cloud copies are encrypted with AES-256-GCM. Without a password they are ordinary ZIP files. **Keep the password:** an encrypted copy cannot be opened without it.

You can restore a copy from this screen or from the welcome screen. The previous notes are saved first, so a restore can be undone.

## Lock

The app opens with a fingerprint or face, a pattern or a PIN of 4–8 digits. You can also choose how long it stays unlocked. When the app lock is on, single chats and folders can be locked too: their text is hidden in search, notifications and widgets.

The lock is available on Android and does not encrypt the notes on the device.

## Other settings

<img src="../doc/screen/01_settings.png" width="230" alt="Theme and language settings"> <img src="../doc/screen/12_settings_mid.png" width="230" alt="Folder, widget, lock and cache settings"> <img src="../doc/screen/14_about.png" width="230" alt="About screen">

Here you choose the theme and language, clear the cache, set the order of tabs and turn error reports on or off. **About** has the version, changelog and update check.
