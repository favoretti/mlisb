# mlisb Help

mlisb shows Markdown the way GitHub would, and lets you edit it in place. This page is itself a Markdown file, opened read-only.

## Reading and editing

- Click into a line to edit it. The syntax shows only where the cursor is.
- A click in a table selects there instead of showing its Markdown. Drag within a cell to select text, double-click for a word, triple-click for the whole cell, or drag across cells to select them. ⌘C copies text, or whole cells as a table that pastes into a spreadsheet or back into Markdown. To edit the table, press Return or right-click and choose **Edit as Markdown**: its Markdown shows with the cursor in that cell. A click in the empty space to the right of a table that is narrower than the text shows its Markdown too. Moving the cursor into the table with the arrow keys, or Source Mode (⌘/), shows it too. Escape or an arrow key goes back from a selected table to the text.
- A diagram, formula or image shows its Markdown when you click it. Settings → Reading can make that a double-click instead.
- **View → Source Mode** (⌘/) shows all the syntax at once.
- **View → Line Numbers** (⌥⌘L) numbers each line of the file in the left margin; Settings → Reading has the same switch. The number beside a line is the one `mlisb file.md:42` opens, even where a paragraph's lines are shown joined.
- A paragraph wraps to the window, as on GitHub, even if the file breaks it into shorter lines. The file keeps its line breaks, and Source Mode shows them. Two spaces or a backslash at the end of a line make a line break that always shows.
- A table too wide for the text spreads into the margins on both sides, centred on the text, and scrolls sideways only if it still does not fit. With line numbers shown it uses only the right margin.
- The title bar shows the full path of the open file.
- Changes save by themselves, one second after you stop typing. Only what you typed changes in the file.
- **File → New Document…** (⌘N) starts a new file. **File → Open…** (⌘O) opens a file or a whole folder.

## Diagrams, math and code

A `mermaid` or `d2` code block draws as a diagram. Put the cursor inside it to see its source.

```mermaid
flowchart LR
    Write --> Save --> Review
```

```d2
direction: right
you -> mlisb: open a file
mlisb -> you: rendered
```

Math goes between dollar signs, like $e^{i\pi} + 1 = 0$, and a code block that names its language is highlighted:

```swift
print("Markdown like it should be")
```

## Seeing what changed

When a file changes on disk while it is open, mlisb reloads it and marks what is different since you last looked: added lines in green, rewritten lines in amber, and a marker where lines were removed. Where a section was rewritten, each line is marked for what happened to it: new lines green, reworded lines amber.

While there are changes, a review bar runs across the top of the text. It shows how many there are, or, once you step to one, which change you are on and what the line said before ("Was: …", or "Removed: …" for a removal).

- ⌥⌘↓ and ⌥⌘↑, or the arrows in the bar, step through the changes and scroll each one into view. Clicking into a change selects it too.
- **Mark Reviewed** (⌥⌘R) marks the change you are on (the one the cursor is in) as reviewed and goes to the next one.
- **Mark All Reviewed** (⇧⌥⌘R) marks every change reviewed.
- **Version History** (⌃⌘H) compares with an earlier version, or restores one. The words that changed are highlighted within each line; drag the window's edge to make it bigger. Versions are kept for 30 days.

If you were typing when the file changed, a banner lets you keep your version or load the new one.

## Finding things

- **Open Quickly** (⇧⌘O) finds a file in the folder, a heading in the document or any menu command.
- **Find in Folder** (⇧⌘F) searches every Markdown file in the sidebar. A folder with more than 20,000 Markdown files is searched up to that number, and the results say so. **Find** (⌘F) searches the document.
- **Table of Contents** (⇧⌘T) and **Problems** (⇧⌘M) open in the panel on the right. Problems lists broken links, anchors that point nowhere, malformed tables and code fences that never close.

## Setting up

Open **mlisb → Settings** (⌘,). Under **General**:

- **Reopen windows from last time.** On by default, so the app comes back as you left it. While the windows reopen, they say so; a tab you have not looked at yet loads its document when you first switch to it.
- **Open files in** a new tab or a new window.
- **Show tabs** across the top, or as a list down the left side. Drag the list's right edge to make it wider or narrower. Right-click a tab in the list to reveal its file in Finder or copy its path.

Under **Setup**:

- **Default app for Markdown files.** Make Default opens every Markdown file with mlisb.
- **Command line tool.** Shows where the `mlisb` command is installed, or how to install it.
- **Coding agents.** Run `mlisb hook install` in Terminal, and every Markdown file your coding agent writes opens in mlisb without taking focus. It works with Claude Code, GitHub Copilot CLI, Codex, Gemini CLI and Antigravity, and sets up each one it finds on your Mac. Codex asks you to approve the hook once, with `/hooks`. `mlisb hook uninstall` removes it.

## From the terminal

```sh
mlisb .                  # open the current folder
mlisb docs/plan.md:42    # open a file at line 42
mlisb notes.md           # creates the file if it does not exist
pbpaste | mlisb -        # read piped text
```

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘N | New document |
| ⌘O | Open a file or folder |
| ⇧⌘O | Open Quickly |
| ⇧⌘F | Find in Folder |
| ⌘F | Find in the document |
| ⌘/ | Source mode |
| ⌥⌘L | Line numbers |
| ⇧⌘T | Table of contents |
| ⇧⌘M | Problems |
| ⌥⌘↓ / ⌥⌘↑ | Next / previous change |
| ⌥⌘R | Mark Reviewed (the current change) |
| ⇧⌥⌘R | Mark All Reviewed |
| ⌃⌘H | Version history |
| ⌘B / ⌘I / ⇧⌘X | Bold / italic / strikethrough |
| ⌘E / ⌘K | Inline code / link |
| ⌘1 / ⌘2 / ⌘3 | Heading level 1 / 2 / 3 |
| ⌘+ / ⌘- / ⌘0 | Bigger / smaller / actual size |
| ⌘, | Settings |

## More

- **File → Export** saves HTML, PDF, JPEG or ePub. A document too long for one JPEG image is refused; export it as PDF. **Edit → Copy as** copies plain text, rich text, Markdown or HTML.
- Press Space on a Markdown file in Finder for a rendered preview. It fills the Quick Look window, so widen the window to see more. A large file shows its first 150 KB.
- Links to other Markdown files open in mlisb. Anything that would leave the app asks first.
- **Help → Third-Party Notices** lists the software mlisb includes, with each license.
- The project, its source and its issue tracker: [mlisb on GitHub](https://github.com/favoretti/mlisb).
