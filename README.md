# Novrin Slides

Presentations for the Mac. Pick a look, write, show.

- **Six themes** with their own colours, fonts and backgrounds. Change the theme and all slides change with it.
- **Everything a slide needs:** text with lists, about 30 shapes, lines and arrows, pictures, tables, and bar, line and pie charts.
- **Guides** help to line things up. Align, same gaps, groups, copies, and undo for everything.
- **Presents** on the whole screen, with calm transitions. With a second screen you see your notes, the next slide and the clock. **Rehearse** shows both in windows.
- **Opens and saves PowerPoint files** (`.pptx`). What the app does not know, such as animations or videos, is named before anything is saved over it.
- **PDF, pictures and printing**, also with notes or with lines to write on.

## Your work is safe

- It is saved by itself, two seconds after a change. Without a file yet, it goes into a safety copy.
- Open PowerPoint files from inside the app, with ⌘O. Slides does not make itself the standard app for them, so it is not listed in the Finder under Open With.
- A PowerPoint file is only written when you press ⌘S. Until then your changes are in a safety copy.
- After a crash your presentation opens again.
- A damaged file, or one from a newer version, is never overwritten. The app says what is wrong.
- When another program changed the file, the app asks and does not overwrite.
- The file as it was when you opened it is kept: File, Show Earlier Versions. The newest 60 stay.
- Macros are never run, and nothing is ever loaded from the internet.

All rules, and the file format, are in [docs/design.md](docs/design.md).

## Keys

| Key | Does |
|---|---|
| Click an empty place, or a picked text | write; Esc ends |
| Just type, or ↩ | write in what is picked |
| Tab and ⇧ Tab | in a list a level deeper or higher, in a table the next cell, otherwise pick the next thing |
| ⇧↩ | a new line in the same paragraph |
| Arrow keys | move what is picked, with ⇧ by ten; with nothing picked, go to the next slide |
| ⇧ click, or drag over the slide | pick several |
| ⌥ drag | drag a copy |
| ⌘ while dragging | move freely, without guides |
| ⇧ while dragging | straight, or the same shape |
| ⇧⌘N | new slide |
| ⌘↩ and ⇧⌘↩ | present from this slide, from the start |
| ⌘1 and ⌘2 | all slides, notes |
| ⌘ + − 0 9 | larger, smaller, actual size, whole slide |
| ⌘E and ⌘P | export, print |

While presenting: → space ↩ or a click go on, ← ⌫ go back, a number and ↩ go to that slide, B is a black screen, W a white one, and **Esc always ends**.

## Limits

- No animations of single things, no sound or video, no shadows, no joined table cells and no own themes yet. Pictures cannot be cropped by hand; cropping from a PowerPoint file is kept.
- A PowerPoint file can look a little different here, above all when its fonts are not on this Mac.
- It has been tried with PowerPoint files made by itself and by hand, and checked with LibreOffice. It has not been tried with PowerPoint itself, or with a real second screen.
- Undo is forgotten when you close the window.
- It has been tried on one Mac with Apple silicon. The download is for Apple silicon only.

## Privacy

It never uses the internet and needs no password. Settings, safety copies and earlier versions stay in `~/Library/Application Support/Novrin Slides`.

## Install

Needs macOS 14 or later and Apple silicon. The app is not signed with a paid Apple account, so macOS blocks it the first time. Try to open it once, then choose **Open Anyway** in System Settings, Privacy & Security.

## Build

- `macos/Sources/SlidesCore`: the presentation, files, PowerPoint, drawing and export, without the window.
- `macos/Sources/NovrinSlides`: the app. It uses `novrin-kit`, which must be in the folder next to this one.

```bash
cd macos && swift test
```

```bash
macos/package.sh
```

The app and the disk image are then in `macos/dist`. The tests work only with invented files in temporary folders.

For trying things out, in a debug build only:

| Setting | Does |
|---|---|
| `NOVRIN_DATA=<folder>` | keeps settings, safety copies and earlier versions there |
| `NOVRIN_DEMO=1` | keeps everything in a temporary folder of its own |
| `NOVRIN_SNAPSHOT=<file.png>` | draws the window into a file and quits; `NOVRIN_SCENE` is `start`, `slide`, `shapes`, `table`, `writing`, `overview`, `chart`, `export`, `print`, `problem` or `presenter`, `NOVRIN_THEME` the name of a theme, `NOVRIN_SLIDE` a number, `NOVRIN_SIZE` is `1200x740` or `smallest` |
| `NOVRIN_SELFTEST=<empty folder>` | drives the app with an invented presentation through its keys, menu, slide, files and shows, crashes a second one, and ends with code 0 when all was right. `NOVRIN_PART` is `edit`, `files` or `show`. Mouse clicks are not in it: macOS ignores made-up ones |
