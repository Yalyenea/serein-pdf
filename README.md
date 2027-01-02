# Serein

<p align="center">
  <img src="Resources/AppIcon.png" width="96" alt="Serein icon">
</p>

A native PDF and EPUB reader for macOS, built with Swift, AppKit, PDFKit, and TextKit.

[Website](https://serein.yfff.me) · [User guide](https://serein.yfff.me/guide.html) · [中文指南](docs/guide.md) · [Intro video](#intro-video) · [Split view demo (17s)](https://serein.yfff.me/#split-demo) · [Download](https://github.com/Yalyenea/serein-pdf/releases/latest) · [Changelog](CHANGELOG.md)

## Intro video

https://github.com/user-attachments/assets/8261abdb-c3dd-422d-9ff4-aa3bc82f0c3b

## Download

Download the latest DMG from [Releases](https://github.com/Yalyenea/serein-pdf/releases/latest), open it, and drag Serein into Applications.

Requires an Apple silicon Mac running macOS 14 or later. Selection translation requires macOS 15 or later.

Choose **Serein → Check for Updates** to see release highlights and instructions, even when you’re up to date. You can keep reading during a download and choose **Install and Restart** when ready.

## Features

![Serein reading a PDF with an outline in the sidebar](Website/assets/serein-reader-light.webp)

- **Blank page.** Press `⌘T` to open a blank tab. Open a PDF or EPUB, or click a recent file beneath the wordmark. Hover over a filename to see its folder. Settings → General → Blank page lets you hide the actions or show up to 20 recent files.
- **EPUB reading.** Adjust the text size, follow links and footnotes, search chapters, and translate selected text. Serein remembers your reading position and text size. TextKit lays out the visible part of the book without a web view.
- **Tabs and windows.** Choose sidebar or titlebar tabs for each window in Settings → Layout. Put the navigator on either side, with vertical tabs opposite it or stacked above it. Drag tabs between windows. Hover over the document button to see hidden tabs, or search the titlebar overflow list when tabs no longer fit.
- **Reading layout.** Choose Compact for an edge-to-edge reader or Comfortable for a small inset with rounded corners. Settings uses the same panel style. On macOS 26 or later, turn Liquid Glass on or off independently.
- **Split reading.** Drag a tab to a pane’s edge to split it, or to its center to replace the document. To compare two parts of one PDF or EPUB, press `B` or `⇧B`, then Return. Each pane keeps its own reading position and zoom. Drag the counter onto another pane to swap them, or to an edge to move the pane. Press `⇧⌘Return` to expand a pane and again to restore the layout.
- **PDF reading modes.** Choose single-page, two-page, or book layouts with optional continuous scrolling.
- **All Pages Overview.** Press `⇧⌘O` to browse thumbnails around your current page. Type a page number or use the arrow keys, hold Space to preview, then press Return to jump or Esc to go back. Pinch to resize thumbnails for each PDF.
- **Navigation.** Pin the floating outline to keep it open. Search the current document or all open PDFs and EPUBs in the window, then close Find to return to the previous panel.
- **Annotations.** Click an existing mark to recolor it, copy the passage, comment or delete. Customize six colors in Settings → General → Annotations. All windows and panes remember your last choice across launches. Export notes as Markdown, plain text, or JSON.
- **PDF editing.** Press `⌘E` or choose an action from **Tools** to add text, images, signatures, shapes, and freehand marks. Drag the toolbar to any edge.
- **Tools & Menus.** In Settings → Tools & Menus, choose a toolbar or context menu. Drag actions to reorder them, switch them on or off, or click a shortcut to record a new one. To keep a signature button handy, choose Reading, set All Toolbars to Always Show, and enable Add Signature.
- **Pages and merging.** Command-click or Shift-click tabs to merge selected PDFs. In All Pages Overview, select pages to move, rotate, delete, extract, or insert. Save page changes manually.
- **PDF copies.** Export an editable copy to keep working, a flattened copy to keep marks visible when annotations are hidden, or a clean copy to remove annotations. Flattening a form makes its displayed values permanent in the copy.
- **Link previews.** Preview internal references in a resizable window, pin them, or open them in a split.
- **Reading tools.** Fit to text width, lock horizontal panning, and follow the cursor with a reading focus band.
- **Copy as LaTeX.** Double-click an equation or select a passage that includes math, then press `⇧⌥⌘C`. Serein keeps the surrounding prose and converts recognized formulas to LaTeX on your Mac.
- **Image copying.** Right-click an embedded image to copy it, or choose Copy Area and drag around a chart, text, or annotations. Release to copy; press Escape to cancel.
- **Themes.** Press `⌘K` then `T` to search the presets. Preview with ↑ and ↓, press Return to save, or press Escape to cancel. Customize the page and window colors separately.
- **Translation.** Translate Chinese and English selections, look up words, and save translations as PDF comments.
- **PDF library.** Browse local folders and reopen recent documents.
- **Live reload.** Read PDFs alongside LaTeX or Typst and see updates as you compile.
- **Presentation.** Present full screen with a pen and laser pointer.
- **Keyboard controls.** A command palette, Vim-style navigation, and customizable shortcuts.

### Reading an EPUB

Press `⌘O` to open a DRM-free, reflowable EPUB 2 or 3 book. Use `⌘=` and `⌘-` to change the text size. The counter shows sections, so `§ 2 / 12` means the second of twelve sections. Click the counter or press `⌥⌘G` to enter a section number. Use `⌘[` and `⌘]` to return from a footnote and jump forward again.

Serein reads XHTML chapters with basic formatting and local images. Fixed-layout books, scripts, and full CSS styling are unsupported. Annotations, page editing, continuous reading across files, and the folder library are PDF features.

### Working with a PDF

[Serein 0.11.0](https://github.com/Yalyenea/serein-pdf/releases/tag/v0.11.0) adds six customizable highlight colors, PDF editing, page organization, and merging.

1. Select text and press `A` to highlight it. Click the mark to choose a different color. To mark several passages, press `A` with no selection, drag over each passage and finish with `Esc`.
2. Press `⌘E` to add text, an image or a handwritten signature. Press Return to finish a text box or Shift-Return to start a new line. Double-click added text to edit it again. Original page text stays intact.
3. Choose **File → Organize Pages** to reorder thumbnails or extract pages. To combine documents, select tabs with `⌘` or `⇧` and choose **File → Merge PDFs**. Set a range such as `1-3, 5` for each source or leave it blank for all pages.
4. Use `⌘S` to save changes. Page changes pause annotation auto-save until you save or undo them. Work on a duplicate if you need to leave the original untouched.

Choose **Export Editable Copy** to keep editing. Choose **Export Flattened Copy** when a recipient's reader hides annotations. The visible additions become page content, while popup comments stay out of the page text.

## Shortcuts

| Action | Shortcut |
|---|---|
| Sidebar tabs / titlebar tabs | `⇧⌘1` / `⇧⌘2` |
| Show or hide vertical tabs / navigator | `⌘B` / `⌥⌘B` |
| Command palette | `⇧⌘P` |
| Choose a theme | `⌘K` then `T` or `⌘T` |
| Print | `⌘P` |
| Open PDFs or EPUBs | `⌘O` |
| All Pages Overview | `⇧⌘O` |
| Find in current document / all open documents | `⌘F` / `⇧⌘F` |
| Copy selection as LaTeX | `⇧⌥⌘C` |
| Highlight / underline / strikethrough | `A` / `U` / `S` |
| Choose a color with the palette open or in continuous markup | `1`–`6` |
| Save an inline comment | `⌘Return` |
| Add or edit comment | `M` |
| Translate selection | `T` |
| Toggle outline | `O` |
| Choose a document for a split to the right / below | `B` / `⇧B` |
| Add a document to the right | `⌥` + click its tab |
| Focus pane left / down / up / right | `⌃H` / `⌃J` / `⌃K` / `⌃L` |
| Expand focused pane / restore layout | `⇧⌘Return` |
| Focus / swap with a neighboring pane | `⌥` / `⌘` + arrow key |
| Close the focused pane / exit split view | `⌘W` / `⌃⌘\` |
| Select tabs 1–3 | Left `⌘` + `1`–`3` |
| Switch reading modes | Right `⌘` + `1`–`4` |
| New blank tab | `⌘T` |
| Open recent documents | `⇧⌘Space` |
| Reopen a closed tab | `⇧⌘T` |
| Switch document in this window | `⌃Tab` |
| Temporarily toggle light / dark | `I` |
| Edit PDF | `⌘E` |
| Undo / redo PDF edits | `⌘Z` / `⇧⌘Z` |
| Save PDF / export editable copy | `⌘S` / `⇧⌘S` |

In Settings → Shortcuts, press `⌘F` to search by name or click the keyboard icon and press a shortcut. In keyboard search, press `⌘K` to see all two-step commands. In a reader window, press the second key within two seconds of `⌘K`.

## Development

Requires Swift 6.1 or later, the macOS SDK, and [just](https://github.com/casey/just).

```sh
git clone https://github.com/Yalyenea/serein-pdf.git
cd serein-pdf
just run
```

```sh
just test             # Run tests
just install          # Install an optimized incremental Release build
just install release  # Install a full Release build
just build            # Build the full Release build/Serein.app
just dmg              # Package a full Release DMG
```

`just test` runs XCTest and Swift Testing separately and checks both final summaries. Swift Testing uses a dedicated main-thread host so AppKit event loops cannot end the run early.

Local installation keeps `-O` optimization and Release behavior, with per-file compilation cached in `.build/install`. The first install initializes this cache. `just build`, `just install release`, `just dmg`, and `just ship` use full whole-module optimization. Local installation currently uses SwiftPM's native build backend, which recent toolchains mark as deprecated.

### GitHub Actions

Reader tests run independently on pull requests and pushes to `main` that change the app, tests, or their build inputs. You can also start them manually. Website checks run separately.

After `just test` and local package checks pass, push a `vX.Y.Z` tag matching `Resources/Info.plist` and `CHANGELOG.md`. Release builds and mounts the DMG, checks the packaged app, and passes the checked files to a separate publishing job. If publishing fails, rerun only the failed job while the artifact is available (seven days).

To build a DMG without publishing it, run **Release** manually with `release_tag` blank. To recover a failed tag build using the current workflow, select `main` and enter the existing tag. The build uses that tag’s source.

See [PROJECT.md](PROJECT.md) for architecture and behavior, [TASKS.md](TASKS.md) for planned work, and [REVIEW.md](REVIEW.md) for engineering debt.

## Acknowledgments

Thanks to Ondřej Pulc for [Textglide](https://github.com/exezbcz/textglide), which inspired Serein’s Copy as LaTeX feature.

## License

[MIT](LICENSE). Copyright © 2026 Yalyenea.
