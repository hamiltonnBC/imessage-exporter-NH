# iMessage Exporter for Mac

A Mac app for [`imessage-exporter`](../imessage-exporter/README.md). It requires macOS 14 or later.

- **Export:** a window for every export and diagnostics option. It runs the same binary as the command line, so the results are identical.
- **Library:** read, search and tag HTML exports. Open a conversation beside the list, search every message at once, and tag messages or add notes to find them again.

## Build

Building requires Xcode and Rust.

```zsh
imessage-exporter-gui/build-app.sh
```

This creates `output/iMessage Exporter.app`, with the exporter inside it.

## Full Disk Access

macOS blocks access to your messages and contacts until you turn on Full Disk Access for the app in **System Settings > Privacy & Security > Full Disk Access**. The app shows a button that opens this page.

By default, the build has an ad-hoc signature that changes every time, so you may need to remove the app from the list and add it again after a rebuild. To avoid this, set `CODESIGN_IDENTITY` to the name of a code signing certificate when you build.

## Library

After an export finishes, click **Review in Library**. To review an older HTML export, choose **Open Export Folder** from the menu at the bottom of the sidebar. The library can't show plain text exports.

- **Search** finds messages that contain every word you type. A word matches from its start, so `leas` finds "lease". Put a phrase in double quotes to match it exactly.
- **Groups** put conversations that belong together under a name and a color, such as Family or Work. Make one with New Group in the sidebar, or right-click a conversation and choose Groups. Click a group to see only its conversations and to search only them; choose a group in the filters or in Insights to limit those to it. A group remembers conversations by file name, so it survives a new export.
- **Filters**, above the conversation list, narrow messages with or without search words: the conversations to look in (one, several or all), who sent it, a minimum length in characters, a date range, the time of day, and whether it has a photo or file, has a link, or is tagged or noted. Results can be sorted by best match, newest, oldest or longest.
- **Insights** compares the conversations of the open export: totals, messages per month, and the conversations ranked by most messages, most photos and files, most data on disk, most text, longest messages, most back and forth, or most active days. Click a conversation to read it beside the ranking. The first time an older library is opened, every transcript is read again to count its photos and files.
- **Click a message** in a conversation to tag it or add a note. Press ⌘1 to ⌘9 to toggle your first nine tags.
- **Tags and notes belong to the message**, not to the export. They reappear when you export the same messages again.
- **Select several messages**: click one, ⌘-click to add or remove one, ⇧-click to take everything up to it, or drag from one message down across others. A tag then goes on all of them at once.
- **Export Excerpt** (⌘E) saves the selected messages as a page of their own, `<name>_excerpt.html`, that looks like the original, with your tags and notes on the messages, a notice headed EXCERPT at the top, and a line wherever messages were left out. Saved outside the export's folder, it takes its photos along in a `<name>_files` folder. The library and Combine Exports skip excerpts.
- **Export Reversed Copy**, in the viewer's More menu and the File menu, saves a copy of a one-to-one conversation with the two sides swapped, as `<name>_reversed.html` beside the original. A notice headed REVERSED VERSION at the top of the copy says what was and wasn't changed. The library and Combine Exports skip these copies.

### The library database

The app keeps its index, tags and notes in one SQLite file:

```
~/Library/Application Support/iMessage Exporter/Library.sqlite
```

Set the `IMESSAGE_EXPORTER_LIBRARY` environment variable to use a different file.

You can query the file with any SQLite tool. The `tagged_messages` view has one row for each tag on each message:

```zsh
sqlite3 -header -column ~/Library/Application\ Support/iMessage\ Exporter/Library.sqlite \
  "SELECT sent_at, conversation, sender, body, note FROM tagged_messages WHERE tag = 'Important' ORDER BY sent_at"
```

| Table or view | Contents |
| --- | --- |
| `tagged_messages` | View: `tag`, `conversation`, `sender`, `is_from_me`, `sent_at`, `body`, `note`, `message_guid`, `tagged_at` |
| `tags` | Tag names and colors |
| `message_tags` | Which messages have which tags |
| `saved_messages` | A copy of every message that has a tag or a note, with the note. The copy stays readable after you delete the export |
| `exports`, `conversations`, `messages` | The search index: export folders, their transcript files, and every message in them. `messages.attachments` and `messages.attachment_bytes` count each message's photos and files |
| `conversation_groups`, `conversation_group_members` | Your groups, and the file name (without `.html`) of each conversation in them |
| `messages_fts` | Full-text index of `messages.body` |

- `sent_at` looks like `2023-03-08T15:26:40` and is in the time zone of the Mac that made the export.
- `message_guid` is the message's ID in the Messages database.
- The app rebuilds the search index tables from the export folders, so don't keep your own data in them.

## Combine exports

If you export, delete old messages, and export again later, you end up with several folders that overlap. **Combine Exports** in the sidebar writes one new folder from them. It only reads the original folders.

- **Each conversation becomes one file**, with its messages in date order and every message once.
- **Files can be named after contacts.** `+15558675309.html` becomes `Jane Doe (+15558675309).html`, using the contacts on this Mac as they are today. This needs Full Disk Access.
- **Attachments are copied** into the new folder, in one subfolder per original export, because every export numbers its attachment folders from 1. Only files the exports saved can be copied: an export made without copying attachments links to files in Messages, and those links stay as they are.
- **The list on the right shows what will be written** before anything is. "Joined" marks files matched by a rule that can be wrong, such as a group chat whose number changed between exports. Turn that option off if a match is wrong.
- **You can combine again.** Next time, add the combined folder and the new export.

How repeated messages are found depends on the exporter that wrote them:

- Exports made since mid-2025 give each message an ID, and those are matched exactly.
- Older exports have no IDs, so their messages are matched by time, direction and text. If two exports were made in different time zones, their times differ and the overlap is kept twice.
- A message that can't be matched for certain is kept. The result can repeat a message, but it never drops one.

Messages from older exports get an ID in the combined folder, which the library needs to search and tag them. So combine an old export, even on its own, before you review it.

## Privacy

- The library database contains the text of your messages. Only your user account can read it, but it is not encrypted, so treat it like the exports themselves.
- The transcript viewer cannot load anything from the internet, and scripts in a transcript don't run. Links open in your browser.
- The app sends an iPhone backup password to the exporter through a pipe. It never saves the password or puts it in the command line, where other processes could read it.
- To read an encrypted backup, the exporter writes a decrypted copy of its messages database to a temporary folder. The app gives each run its own folder and deletes it afterward, even if you cancel.
- The app remembers your export settings, but not the people and date filters.

## Develop

```zsh
swift test --package-path imessage-exporter-gui
```

- `Sources/ExporterKit` has no interface code. It turns settings into arguments, runs the exporter, reads and combines transcripts, and owns the library database.
- `Sources/ExporterApp` is the SwiftUI app.
- `make-icon.swift` draws `AppIcon.icns`.

The library reads messages from the exported HTML, so `TranscriptParser` and `Combiner` depend on the exporter's HTML templates, and `Combiner` also on the HTML that older versions wrote. If you change how a message starts or where its ID appears, update both and their tests.

When you add an option to the exporter, add it to `ExportSettings` too.

These environment variables help when trying the app out on made-up data:

| Variable | Effect |
| --- | --- |
| `IMESSAGE_EXPORTER_BIN` | Use this exporter binary, for `swift run` |
| `IMESSAGE_EXPORTER_LIBRARY` | Use this library database |
| `IMESSAGE_EXPORTER_CONTACTS` | Look up contact names in this contacts database |
| `IMESSAGE_EXPORTER_COMBINE` | Open on Combine Exports with these folders, separated by colons |
