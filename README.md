# imessage-exporter

This crate provides both a library to interact with iMessage data as well as a binary that can perform some useful read-only operations using that data. The aim of this project is to provide the most comprehensive and accurate representation of iMessage data available.

This free and open-source software can:

- Save, export, backup, and archive iMessage data to open, portable formats
- Preserve multimedia content (images, videos, audio) from conversations
- Facilitate easy migration of message history between devices and platforms
- Run diagnostics on the iMessage database
- Give you full ownership and control over your communication history
- Support compliance with data retention policies or legal requirements
- Run on macOS, Linux, and Windows

## What this fork adds

This fork of [ReagentX/imessage-exporter](https://github.com/ReagentX/imessage-exporter) adds a Mac app on top of the exporter. The command line tool still works as before. The screenshots show made-up messages.

- **A Mac app for exporting.** Every command line option is a control in a window, with progress, a log, and a notice when Full Disk Access is missing.
- **A library for reviewing exports.** Search every message in an export at once, open a conversation beside the results, and jump straight to a message.
- **Tags and notes.** Click a message to tag it or write a note. Tags, notes and the search index live in one SQLite file that you can query yourself.
- **Combine Exports.** Merge overlapping export folders into one, keeping each message once and copying the attachments.
- **Groups.** Put conversations together under a label, such as Family or Work, then browse, search and compare just that group.
- **Filters.** Find messages by length, person, sender, date, time of day, photos, links or tags, with or without search words.
- **Insights.** See which conversations hold the most messages, photos and data, how much of it is yours, and how busy each month was.
- **Excerpts.** Select messages by clicking or dragging across them, tag them all at once, and save just those messages as a page of their own, clearly marked EXCERPT.
- **Reversed copies.** Save a one-to-one conversation with the two sides swapped, as it looked on the other person's phone, clearly marked REVERSED VERSION.
- **Files named after contacts.** `+15558675309.html` becomes `Jane Doe (+15558675309).html`, for new exports and for ones you already have.

Search all messages, then open any result in its conversation and tag it:

![Search results with a conversation open beside them](/docs/gui/review.jpg)

![Search across every conversation](/docs/gui/search.jpg)

Combine several export folders, with a preview of every file before it is written:

![Combine Exports](/docs/gui/combine.jpg)

The exporter itself gained three options that the app uses: `--contact-filenames`, `--plain-progress` and `--lookup-contacts`.

To build and use the app, see [imessage-exporter-gui/README.md](imessage-exporter-gui/README.md).

## Example Export

![HTML Export Sample](/docs/hero.png)

## Binary

The `imessage-exporter` binary exports iMessage data to `txt` or `html` formats. It can also run diagnostics to find problems with the iMessage database.

Installation instructions for the binary are located [here](imessage-exporter/README.md).

## Library

The `imessage_database` library provides models that allow us to access iMessage information as native, cross-platform data structures.

Documentation for the library is located [here](imessage-database/README.md).

### Supported Features

Support for every iMessage feature as of macOS Golden Gate 27.3.1 (26C91) and iOS 27.3.1 (24C101):

- iMessage, RCS, SMS, and MMS
- Multi-part messages
- Replies/Threads
- Formatted text
- Attachments
- Expressives
- Tapbacks
- Stickers
- Apple Pay
- Group chats
- Digital Touch
- URL Previews
- Audio messages
- App Integrations
- Edited messages
- Business messages
- Handwritten messages

See more detail about supported features [here](docs/features.md).

## Frequently Asked Questions

The FAQ document is located [here](/docs/faq.md).

## Special Thanks

- All of my friends, for putting up with me sending them random messages to test things
- [SQLiteFlow](https://www.sqliteflow.com), the SQL viewer I used to explore and reverse engineer the iMessage database
- [Xplist](https://github.com/ic005k/Xplist), an invaluable tool for reverse engineering the `payload_data` plist format
- [Compart](https://www.compart.com/en/unicode/), an amazing resource for looking up esoteric unicode details
- [GNU Project](https://github.com/gnustep/libobjc) and [Archive.org](https://archive.org/details/darwin_0.1), for hosting source code referenced to reverse engineer the `typedstream` format
