# WES

**English** | [한국어](README.ko.md)

**Want to Edit Subtitle** — a macOS app for fixing subtitle text and timing while watching the video.

Open a folder, open a video with its subtitles, edit lines in a table, adjust times on the waveform, and save.

> [!WARNING]
> WES changes real files on your disk (saving subtitles, renaming files). Back up important files and try it on a test folder first.

## Features

- **File list.** Selecting a file highlights the files that belong to it by name: blue for files that open together (video and subtitles), green for an mkv and its subtitles.
- **Rename with partners.** Renaming a video or subtitle also renames its partners, as long as the language code (`.ko`, `.en`, …) stays the same. Changing, adding or removing a code renames that file only. Files open in a tab can't be renamed.
- **Video tabs.** Videos (mp4, mov, m4v) open with their subtitles. A tab without a video plays a blank one, so you can edit subtitles alone.
- **Subtitles.** SRT, SMI and ASS/SSA. Edit text in the table, add, delete, swap and merge lines, undo and redo. Subtitle > Duplicate… copies a subtitle to a new SRT file, for example to translate it. Saving keeps the file's formatting and changes only what you edited. ASS/SSA files can be edited but not created; their override tags are kept in the text, the video shows the plain text without positioning or styles, and overlapping lines are allowed. UTF-8, UTF-8 BOM, UTF-16 and CP949 are detected, and other encodings can be chosen with Reopen with Encoding. A red line in the first column of the table marks where lines were deleted until you save.
- **Overlapping subtitles.** A bar on the bottom row stops at its neighbors; drag it upward to overlap them (SRT and ASS/SSA). Overlapping bars are stacked into rows, up to the number set in Settings, and you can scroll over the bars for more. The buttons next to the audio menu jump between overlaps and show how many subtitles are on screen.
- **Compare.** Shows another subtitle in the tab (or another SMI language) side by side with different times highlighted. Text can be edited on both sides, and each has its own bar row above the waveform. The video splits into two screens, one per subtitle, in the same order as the tables (side by side with the tables at the bottom, stacked with the tables on a side). Drag the line between the tables to change their widths. View > Show Video hides the video to give the tables more room.
- **Waveform.** Drag subtitle bars to move them or change their start and end. Click the waveform to set the start marker and right-click for the end marker, to play or adjust a section. Drag the waveform to scroll, drag the green range to move it, or click it to clear it.
- **Timing tools.** Shift times, convert frame rates, estimate the frame rate from a marker.
- **Appearance.** Font, size, color, border and shadow of the subtitle on the video.
- **mkv.** Convert to mp4 and extract subtitles, one file or a whole folder. Originals are kept. You can also copy the ffmpeg command or save it as a script.
- **SMI to SRT** conversion.

## Usage

1. **Open a folder** — File > Open Folder… (⇧⌘O).
2. **Open a video or subtitle** — double-click or ⌘O. You can also drag files from Finder onto the video area.
3. **Edit** — double-click a line or press ↩ to edit its text, drag its bar on the waveform to change the time, and use **Add Sub** to add a line at the current time.
4. **Save** — ⌘S.

## Keyboard Shortcuts

| Action | Key |
|---|---|
| Open the selected item / Open Folder… | ⌘O / ⇧⌘O |
| Enclosing folder (file list focused) | ⌘↑ or ← |
| Go into the selected folder (file list focused) | → |
| Rename (file list focused) | ↩ |
| Play / pause | Space |
| 10 s back / forward | ← / → (while the file list is focused: only while playing) |
| Volume (while playing) | ↑ / ↓ |
| Edit the selected line / delete it | ↩ / ⌫ |
| Deselect the line | Esc |
| Jump to a line 1 / 5 minutes away | ⇧↑↓ / ⌘↑↓ |
| Swap with previous / next line | ⌥↑ / ⌥↓ |
| Merge with previous / next line | ⌥⇧↑ / ⌥⇧↓ |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Save / Refresh | ⌘S / ⌘R |
| Show the subtitle source | ⌥⌘U |

## Requirements

- macOS 27 or later
- Xcode 27 or later (to build)
- [ffmpeg](https://ffmpeg.org) for mkv conversion and subtitle extraction: `brew install ffmpeg`. WES looks for it in `/opt/homebrew/bin` and `/usr/local/bin`.

## Building

1. Clone the repository.
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your Team ID and bundle ID prefix. This file is ignored by git, so your signing settings stay out of commits. (Without it, macOS may ask for folder access again on every build.)
3. Open `WES.xcodeproj` in Xcode and run (⌘R).

> [!NOTE]
> The app is not sandboxed so that it can edit files in any folder you open and run ffmpeg.

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
