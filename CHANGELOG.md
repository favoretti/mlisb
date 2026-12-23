# Changelog

What changed in each released version of mlisb, newest first. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.25] - 2026-12-23

### Changed

- **Clicking a table no longer opens its Markdown.** A click now selects in the table, so you can
  copy from it. To edit a table, do one of these:
  - click a cell and press Return;
  - right-click a cell and choose **Edit as Markdown**;
  - move the cursor into the table with the arrow keys;
  - or turn on Source Mode (⌘/) to see all the Markdown at once.

  The Markdown opens with the cursor in the cell you were on and that cell's text selected.
  Escape or an arrow key goes back from the selected table to the text.

### Added

- Tables you can copy from. Drag within a cell to select text, double-click for a word,
  triple-click for the whole cell, or drag across cells to select them; Shift-click extends.
  ⌘C copies text, or whole cells as a Markdown table, an HTML table and tab-separated text, so
  they paste as a table into a spreadsheet or back into a Markdown file. Right-click offers
  Look Up, Copy, Select All Cells and Edit as Markdown.
- Settings → Reading → **Show the Markdown of a diagram, formula or image on**: Click (as
  before) or Double-click.

## [0.1.24] - 2026-12-22

### Changed

- A table too wide for the text uses the free space on both sides of it, centred on the text, before
  its cells wrap or it scrolls. It used only the space on the right, so a wide table could scroll
  next to an empty left margin. With line numbers shown, it still uses only the right side.

### Fixed

- A link in a table shows only its text, as in the rest of the document. It showed its whole
  Markdown source, address included, and a long address made the column that wide, so a table of
  links scrolled sideways even in a wide window.

## [0.1.23] - 2026-12-16

### Fixed

- A table that mixes left-to-right and right-to-left text reads in the right order. An English
  cell that opens with a Hebrew or Arabic quote was laid out right to left, with its brackets and
  words out of place. The table now takes one direction from all of its text.

## [0.1.22] - 2026-12-08

0.1.21 was tagged but never published; its changes are here.

### Changed

- Review marks tell new text from reworded text. When an agent rewrites a section, added lines and
  tables are green and only the lines that were reworded are amber, with the changed words marked.
  Before, a section that grew from a few lines to a hundred showed as one amber block.
- A very large rewrite, a moved section or changed line endings show as separate changes instead of
  one block from the first difference to the last.
- A selection longer than 20,000 characters, such as Select All in a large document, shows Markdown
  syntax only in its last paragraph. Shorter selections show it throughout, as before.
- A Quick Look preview shows the first 150 KB of a file, cut at a line break. Previewing a 1 MB
  file took 18 seconds.
- Folder search covers up to 20,000 files instead of 5,000 and says when it stopped there.

### Fixed

- Documents with many wide tables use far less memory: a 300 KB document with 190 of them took
  2.4 GB after opening and takes about 150 MB now. Only the tables near what you are looking at are
  kept ready, and tables you scroll past give their memory back.
- Resizing the window or toggling the panel no longer adds memory for every new width.
- Typing in a document with wide tables no longer lays the whole document out after each key.
- A wide table could drift away from its place in the text after an edit followed by scrolling
  elsewhere.
- Large documents open about twice as fast, and so does reloading one that changed on disk.
- The scroll bar no longer changes length while you scroll a long document, and the end of the
  document stays reachable after pressing Return near the top.
- Select All and other very long selections no longer hitch in large documents.
- The green or amber tint of a changed table covers the table. It was drawn where the table's hidden
  source text sits, as a band above the table and thin strips beside it.
- Review marks redraw only for the text on screen; one change covering most of a large file made
  every scroll step slow.
- Typing in a large file is lighter: tracking what you changed, the review baseline and line
  numbers no longer copy the whole document on each key.
- Exporting a very long document as JPEG uses a lower resolution when the image would be too tall,
  and says to use PDF when it cannot fit. Before, it allocated gigabytes and then failed.

## [0.1.20] - 2026-12-08

### Changed

- The Table of Contents and Problems panel opens and closes in one step, without the slide. In
  documents with tables the slide stuttered at three to five frames.
- A code block is syntax-coloured only when its fence names a language. A block without one used to
  be guessed, which took about a second for a 200-line block.
- Find highlights the 2,000 matches around the current one. The count and Next/Previous still cover
  every match.
- While you drag a window's edge, tables keep their size and redraw when you let go.
- The Contents list follows your typing after half a second instead of on every keystroke.

### Fixed

- Closed tabs and files you had moved on from in a folder stayed in memory until you quit, with
  their layout and table images; after a day of use that could be gigabytes. They are released now.
- History cleanup at launch could drop a version saved while it ran, or forget which changes you
  had reviewed. It is also much faster for files with many versions.
- A file an agent writes in several pieces reloads once, when the write has finished. Before, each
  piece reloaded the document and was kept as a version in its history.
- Find in a large document no longer hangs: a one-letter search in a 300 KB file took 44 seconds.
- Typing a code block's language, a footnote's text, or in a paragraph that mentions a tag such as
  `<pre>` or `Array<Payload>` no longer restyles the whole document on every keystroke, and typing
  in a very long paragraph no longer re-parses it.
- Typing is lighter while the Table of Contents panel is closed; it was kept up to date unseen.
- Opening or closing the panel no longer resizes the editors of other tabs.
- A diagram that finishes rendering no longer restyles every other open document.
- Windows that are hidden or minimised no longer wake the app four times a second.
- The agent hook (`mlisb notify`) returns at once for edits to files that are not Markdown.

## [0.1.19] - 2026-12-06

### Fixed

- Mark Reviewed acts on the change the cursor is in. Clicking into a change selects it in the review
  bar, and clicking into unchanged text clears the selection. Before, the bar kept the change you
  last stepped to, so Mark Reviewed could mark a different change from the one you clicked.
- Opening and closing the table of contents is smooth again in long documents with tables. Each
  frame of the panel's animation laid out the whole document again.

## [0.1.18] - 2026-12-04

### Fixed

- A file that starts with a UTF-8 byte-order mark keeps it when saved. Before, the first save after
  an edit dropped it, and `git diff` showed a change on the first line that nobody made.

## [0.1.17] - 2026-12-03

### Added

- `mlisb hook install` works with GitHub Copilot CLI, Codex, Gemini CLI and Antigravity as well as
  Claude Code. With no names it sets up every agent it finds on your Mac; `mlisb hook install codex`
  sets up just one. Codex asks you to approve the hook once, with `/hooks`.
- `mlisb notify` opens every Markdown file one edit touched, such as all the files in a Codex patch.

## [0.1.16] - 2026-11-27

### Changed

- Reviewing changes happens in a review bar across the top of the text, there whenever a file has
  unreviewed changes. It counts them, says which one you are on, and shows what a changed or removed
  line said before. The review buttons left the toolbar; Version History stays there.
- **Mark Reviewed** (⌥⌘R) marks only the change you are on and goes to the next one.
  **Mark All Reviewed** (⇧⌥⌘R) marks them all.

### Fixed

- Stepping to the next or previous change scrolls it into view, and so do jumps from the Table of
  Contents and `mlisb file.md:N` to a place off screen. They selected the text without scrolling to it.

## [0.1.15] - 2026-11-27

### Changed

- The review controls in the toolbar are quieter. The counts of added, changed and removed lines
  show under the window's title instead of in a pill of their own, and previous, next and
  **Mark Reviewed** share one plain button group instead of a filled blue button.

## [0.1.14] - 2026-11-27

### Changed

- The review controls moved from a bar along the bottom to the toolbar, top right: the counts in the colours of
  their marks in the margin, previous and next change, a prominent **Mark Reviewed**, and **Version History**,
  which is now there even when nothing changed. When the selected change is a removal, a note floating at the
  bottom of the text shows what was taken out.

### Added

- **Line numbers.** View → Line Numbers (⌥⌘L), or Settings → Reading, numbers each line of the file in
  the left margin. The number beside a line is the one `mlisb file.md:N` opens, also where a paragraph's
  lines are shown joined. Off by default.
- Right-clicking a tab in the list down the left side offers **Reveal in Finder** and **Copy Path**.

## [0.1.13] - 2026-11-20

### Fixed

- Tables in HTML, PDF, JPEG and ePub exports, and when copied as HTML or rich text, format what is inside their
  cells: `code`, bold, italics and links show as such instead of as raw Markdown with backticks.
  Centred and right-aligned columns keep their alignment.

## [0.1.12] - 2026-11-20

### Fixed

- **Version History** shows each line in full: long lines wrap instead of running off the edge, and
  the words that changed inside a line are highlighted. The window can be resized and keeps its size.
- The About window shows "Help → Third-Party Notices" with a real arrow instead of garbled characters.

## [0.1.11] - 2026-11-19

### Fixed

- A Mermaid diagram with a line break in a label (`<br/>`) draws instead of failing with "renderer
  did not produce an SVG", and labels break where you put the line breaks, not in the middle of a
  word.
- HTML export and **Copy as HTML** link an address written as `www.…` to `http://`, as GitHub does;
  on macOS 27 it became `https://`.

## [0.1.10] - 2026-11-19

### Changed

- Reopening many tabs at launch is faster: a tab in the background builds its editor when you first
  switch to it, and all editors share one syntax highlighter. With 17 tabs, every tab has its file
  after about 4 seconds instead of 7.
- While last time's windows reopen, a window shows "Reopening documents…" instead of offering a new
  document, and the tabs stay unnamed until their files arrive instead of all reading "mlisb".

### Fixed

- With tabs down the left side, the system's tab bar no longer flashes across the top at launch.

## [0.1.9] - 2026-11-19

### Changed

- The third-party notices open in their own window from **Help → Third-Party Notices**, which you can
  resize and search, with each license in a wrapping block. The About window only points there; its
  credits view could not be resized and cut off long lines.

## [0.1.8] - 2026-11-19

### Changed

- The list of tabs down the left side can be resized: drag its right edge. Double-click the edge for
  the default width. The width is the same in every window.

### Fixed

- The scroll bar shows while you scroll.
- Clicking a heading in Table of Contents scrolls to it, also far down a long document.
- Stepping through changes (⌥⌘↓ / ⌥⌘↑) scrolls to a change that is far down.
- The document's height no longer shifts while scrolling after the window changes width.

## [0.1.7] - 2026-11-19

### Changed

- The Quick Look preview fills the width of its window: widening the window widens the text,
  tables and code blocks instead of keeping a fixed column.

## [0.1.6] - 2026-11-19

### Changed

- The lines of a paragraph are joined and re-wrapped to the window, as GitHub shows them, so a file
  wrapped by hand no longer reads as a ragged column. The same goes for a list item's continuation
  lines and the lines of a quote. The file keeps its line breaks; Source Mode shows them, and a hard
  break (two trailing spaces or a backslash) stays a line break.
- Code blocks use the free space to the right of the text column, as wide tables already did.
- The title bar shows the full path of the open file, with the home folder as `~`. Tabs still show
  only the name.

### Fixed

- A line no longer wraps between a link and the punctuation after it, which left a lone `)` at the
  start of the next line.

## [0.1.5] - 2026-11-18

### Added

- Tabs can be shown as a list down the left side of the window: Settings → General → Show tabs.
  A folder tab keeps its file tree beside the list. Each tab has a close button on hover and a
  menu with Close Tab, Close Other Tabs and Move Tab to New Window; New Tab sits at the bottom.

## [0.1.4] - 2026-11-18

### Added

- Settings → General → Open files in: a file opened while a window is already showing becomes a
  new tab or a new window. The default is a new tab.

## [0.1.3] - 2026-11-18

### Added

- The windows that were open come back when mlisb starts, including after an update's Install and
  Relaunch. Settings → General → Reopen windows from last time turns this off.

### Fixed

- A document is saved when the app quits, so an edit typed in the last second before quitting is
  no longer at risk.

## [0.1.2] - 2026-11-18

### Changed

- A table too wide for the text column spreads into the free space on its right before its cells
  wrap tightly or it scrolls sideways.

## [0.1.1] - 2026-11-18

### Added

- Settings → Setup: make mlisb the default app for Markdown files, see where the `mlisb` command
  is installed or how to install it, and copy the command that connects Claude Code.
- File → New Document (⌘N), and a New Document button on the empty window. A new document is a
  file from the start, so it asks where to save first.
- Help → mlisb Help opens a built-in guide.

### Fixed

- Installing with Homebrew no longer prints a deprecation warning about the minimum macOS version.

## [0.1.0] - 2026-11-18

First release.

### Added

- Live editing of Markdown as GitHub would show it: the syntax appears only where the cursor is,
  and Source Mode (⌘/) shows all of it. Bytes that were not edited are saved back unchanged.
- Mermaid and D2 diagrams, math and highlighted code blocks, drawn in place with nothing to
  install.
- GitHub Flavored Markdown: tables, task lists, alerts, footnotes, front matter, reference links,
  strikethrough, autolinks and a safe subset of HTML.
- Change review: when a file changes on disk it reloads, and what is new since the last review is
  marked as added, rewritten or removed. Next and previous change, Mark Reviewed, and a local
  version history with compare and restore, kept for 30 days.
- A banner to keep your version or load the new one when a file changes while it has unsaved
  edits.
- Folder windows with a file tree: new file or folder, rename, drag to move, Move to Trash, Reveal
  in Finder, and a preview for images and PDFs.
- Open Quickly for files, headings and menu commands; Find in Folder; a table of contents; a
  Problems list for broken links, missing anchors, malformed tables and unclosed code fences.
- The `mlisb` command: open files and folders, open at a line (`file.md:42`), create a missing
  file, read piped text, and `mlisb hook install` to open every Markdown file Claude Code writes.
- Export to HTML, PDF, JPEG and ePub; copy as plain text, rich text, Markdown or HTML.
- Quick Look preview of Markdown files in Finder.
- Links to other Markdown files open in the app; anything that would leave the app asks first.
- Settings for text size and line width.
- Automatic updates, a Homebrew cask, and third-party license notices in the About window.

[Unreleased]: https://github.com/favoretti/mlisb/compare/v0.1.25...HEAD
[0.1.25]: https://github.com/favoretti/mlisb/compare/v0.1.24...v0.1.25
[0.1.24]: https://github.com/favoretti/mlisb/compare/v0.1.23...v0.1.24
[0.1.23]: https://github.com/favoretti/mlisb/compare/v0.1.22...v0.1.23
[0.1.22]: https://github.com/favoretti/mlisb/compare/v0.1.20...v0.1.22
[0.1.20]: https://github.com/favoretti/mlisb/compare/v0.1.19...v0.1.20
[0.1.19]: https://github.com/favoretti/mlisb/compare/v0.1.18...v0.1.19
[0.1.18]: https://github.com/favoretti/mlisb/compare/v0.1.17...v0.1.18
[0.1.17]: https://github.com/favoretti/mlisb/compare/v0.1.16...v0.1.17
[0.1.16]: https://github.com/favoretti/mlisb/compare/v0.1.15...v0.1.16
[0.1.15]: https://github.com/favoretti/mlisb/compare/v0.1.14...v0.1.15
[0.1.14]: https://github.com/favoretti/mlisb/compare/v0.1.13...v0.1.14
[0.1.13]: https://github.com/favoretti/mlisb/compare/v0.1.12...v0.1.13
[0.1.12]: https://github.com/favoretti/mlisb/compare/v0.1.11...v0.1.12
[0.1.11]: https://github.com/favoretti/mlisb/compare/v0.1.10...v0.1.11
[0.1.10]: https://github.com/favoretti/mlisb/compare/v0.1.9...v0.1.10
[0.1.9]: https://github.com/favoretti/mlisb/compare/v0.1.8...v0.1.9
[0.1.8]: https://github.com/favoretti/mlisb/compare/v0.1.7...v0.1.8
[0.1.7]: https://github.com/favoretti/mlisb/releases/tag/v0.1.7
[0.1.6]: https://github.com/favoretti/mlisb/releases/tag/v0.1.6
[0.1.5]: https://github.com/favoretti/mlisb/releases/tag/v0.1.5
[0.1.4]: https://github.com/favoretti/mlisb/releases/tag/v0.1.4
[0.1.3]: https://github.com/favoretti/mlisb/releases/tag/v0.1.3
[0.1.2]: https://github.com/favoretti/mlisb/releases/tag/v0.1.2
[0.1.1]: https://github.com/favoretti/mlisb/releases/tag/v0.1.1
[0.1.0]: https://github.com/favoretti/mlisb/releases/tag/v0.1.0
