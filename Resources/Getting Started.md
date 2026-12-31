# Welcome to Leafglide

Open a Markdown file to start reading. Leafglide remembers your place on this Mac.

## Open a file

Choose Open in the toolbar or drag a document or folder into this window. Press **⌘O** to select one or more files.

Without a folder open, **Files** lists the documents in this window. A book icon marks the current one. Click a name to switch documents or hover to see its path. Choose **Open folder…** to browse other files in a folder.

Press **⌘,** and choose **General → Language** to change the interface language or follow macOS. **Help → User guide** opens the guide in that language. Finder’s Quick Look extension follows the system language.

With a folder open, **Files** lists Markdown documents by default. Enable **Show and search TXT files in folders** in Reading settings → General to include text files. Click a file to open it in its own tab. Clicking an open file returns you to its tab. An angled arrow marks tabs from outside the folder.

The start page suggests Leafglide only when another app opens `.md` files by default. Choose **Set up…** to change the default and see how to enable Quick Look. Dismiss the suggestion once to hide it for a week, or a second time to hide it permanently. You can always use **Leafglide → Default app & Quick Look…**.

> [!TIP]
When you collapse a section in the outline, its heading stays highlighted while you read its subsections. Expand it to see the current subsection.

Press **⌘J** to open the sidebar and focus the outline search field, or click the search field below Outline. Type part of a heading to see matching sections with their parents. Use ↑ and ↓ to select a match and press Return to jump. Clear the filter to restore collapsed sections or press Esc to exit outline search.

Press **⌥⌘J** to focus the current section in the outline. Browse with ↑ and ↓. Press ← to collapse a section or move to its parent, and → to expand it or move to its first child. Return or Space jumps to your selection. Esc returns to the text without moving your reading position.

Press **⌘L**, type a line number and press Return to view that line in the Markdown source. Press Esc to cancel or ⌘[ to return after a jump.

Press **⌘Y** to search this tab’s navigation history. Enter a file name, folder, heading or passage, then select a location and press Return. Right-click the Back or Forward arrow to see just that direction.

When searching headings, tabs or recent files, press ↓ and Return immediately after typing to open the second match. If only one item matches, it stays selected. Editing the query cancels any pending jump.

Press Esc to return to the outline, search field or file list you were using before opening navigation. The search field keeps your text selection.

Each press of **Esc** dismisses one layer. If folder search and Find are both open, Esc closes the search panel and keeps Find open. After you click back in the document, Esc closes the search you used most recently and keeps your reading position.

With search closed, Esc clears a selection. Use the Cancel button to stop copying or loading. Close the follow bar to stop following new content.

Jumping to a line number highlights the entire source line for two seconds, including the line number on blank lines. A brief highlight marks other destinations. With Reduce Motion enabled in macOS, the highlight stays still for about a second. Reading, refreshing, preparing tabs and copying also use static icons.

> Press ⌘[ to return after a jump. Try opening [Reading settings](#reading-settings).

## Windows and tabs

Press **⌘N** for a new window or **⌘T** for a new tab. You can also right-click Leafglide in the Dock and choose **New window** or **New tab**. The **+** button on the right of the toolbar opens a new tab. Each window has its own folder and tabs.

When opening a folder with **⇧⌘O**, choose **New window** to leave this window as it is, or **Current window** to switch the sidebar folder and keep your tabs. Select **Remember my choice** to save the preference on this Mac. To see the prompt again, choose **Reading settings → General → Open folder → Ask every time**.

Open or drop several files together to create tabs in the order macOS lists them. The last file opens first. Leafglide reads the other files when you select their tabs. You can cancel while the tabs are being prepared.

Drop Markdown files, TXT files or folders into the window. For longer transfers, the progress bar shows how many items have been processed. If an item is unsupported, unreadable or times out, the other documents still open. Each window shows one folder. If you select several, the last one opens. Switching tabs while a drop is in progress keeps the new files in background tabs.

Click the down arrow at the right end of the tab bar to see all tabs. Use **⇧⌘]** and **⇧⌘[** to move between them. For files with the same name, the second line shows the folders that distinguish them. Hover over a name to see the full path.

Drag a tab to the insertion line to reorder it or move it to another window. You can also drop it on another reading pane or start page. To detach a tab, right-click it and choose **Move to new window**.

The start page groups **Recent items** into **Folders** and **Files**, with up to 30 entries each. Click a folder to resume the last document and restore tab order and reading positions. Background tabs load when selected.

Click the arrow beside a folder to see the last 30 documents you visited there. Tabs you closed stay in this list without reopening automatically. Documents opened separately appear under **Files**. Right-click a file or folder to remove it from the list.

Press **⌥⌘O** or click the magnifying glass next to Recent items to search recent files. Type words from the folder and file name together, such as `design budget`. Use ↑ or ↓ to select, Return to resume and Esc to cancel. Search is unavailable when history is off or the list is empty.

Press **⌘P** to search this window’s open tabs. Type words from both the folder and file name, such as `design budget`. Use ↑ or ↓ to select, Return to switch and Esc to cancel. The down arrow opens the search field when more than seven tabs are open.

Press **⌘W** to close a tab or **⇧⌘W** to close the window. Closing the last document keeps any open folder and other tabs available. Leafglide quits when you close the last reader window.

While the window remains open and history is on, press **⇧⌘T** to reopen a closed document. Each window remembers up to ten closed documents, including your reading position, view mode and any short search still open. Clearing Open Recent or closing the window clears this temporary list.

The percentage on the start page shows your last position. A Source label means the file will reopen in Markdown source. To start at the top of the rendered document, right-click the file and choose **Read from Beginning**. Press **⌘[** to return to your previous spot. Clearing the list keeps your reading positions.

Open Recent returns to an existing window for that file. To keep two places in the same document, choose File → Open in New Window.

## Startup and history

Press **⌘,** and choose **Startup & history**. A file you open from Finder takes priority.

- **Restore windows and tabs** is the default. If you quit on the start page, Leafglide returns there. Background tabs load when selected.
- **Show the start page** keeps recent files and reading positions. Pick a document when you’re ready to resume.
- **Don’t save reading history** asks for confirmation. It clears file and folder history, saved positions and sessions from Leafglide’s current archive, and clears recently closed tabs in all windows. Reopening with ⇧⌘T is disabled. Open files stay available. If you turn history back on, Leafglide saves positions for documents still open.

These choices leave your files, folder permissions, editor preference and macOS Recent Items unchanged. To tidy up the start page and keep reading positions, choose Clear list.

## Global search

Press **⇧⌘F** to search filenames and text together. Search includes all documents open across windows, including TXT files. With a folder open, it also searches its Markdown files and subfolders, plus TXT files if enabled. Each file appears once. Use **Aa** to match case.

Exact filenames appear first. Text matches are grouped by file. Click the arrow to collapse or expand a group. Use **↑ ↓** to choose a result and Return to open it. A text result takes you to the matching passage. A folder opens in the sidebar. Press Esc to close the panel.

Search shows up to 10,000 results. Stopping a scan keeps the results found so far. Click Refresh to search again. Choose **… → Close folder** to keep the tabs open.

## Bookmarks and notes

Click in the left margin or press **⌘D** to toggle a bookmark at the selection or current reading position. Press **⌘Z** to undo.

Drag to select text or double-click a word to show a toolbar next to the selection. Use it to add a note, copy text, or toggle a bookmark. To hide it, turn off **Show toolbar when selecting text** under **Reading settings → Reading**.

Notes can span paragraphs. You can also right-click and choose **Add note**, click the bubble in the right margin, or press **⇧⌘N**. Press **Return** to save or **Shift + Return** for a new line. **⌘↩** also saves. Esc keeps the draft available in Marks. Cancel discards it.

Press **⌥⌘3** to open Marks. Search this file or all files by name, excerpt or note. Select a result to jump and press **⌘[** to return within the document. Use the eye to hide marks in the text, right-click an entry to copy or delete it, or use the sidebar menu to export marks as a separate Markdown file.

Click text with a dotted underline to read its note. Links, footnotes and formulas keep their usual click actions. Right-click the text and choose View note, or click the margin bubble. After a large file changes, the reader looks for moved passages when scrolling pauses. If several locations match equally well, relink the mark manually.

File paths, excerpts and notes stay on this Mac independently of reading history. The original files are unchanged. In streamed documents, select text within one loaded section. If an edit makes a location uncertain, open the unlinked entry, choose Relink, select the new text and confirm. Finder Quick Look does not show your marks.

## Shortcuts

| Action | Shortcut |
|:---|:---|
| Previous / next heading | ⌥⌘[ / ⌥⌘] |
| Back / forward | ⌘[ / ⌘] |
| Search navigation history | ⌘Y |
| Focus document outline | ⌥⌘J |
| Search outline | ⌘J |
| Go to source line | ⌘L |
| Page down / up | Space / ⇧Space |
| Document start / end | ⌘↑ / ⌘↓ |
| Toggle sidebar | ⇧⌘S or ⌃⌘S |
| Switch to Outline / Files | ⌥⌘1 / ⌥⌘2 |
| Match case in the outline | ⌃⌘C |
| Clear the outline filter | ⌥⌘⌫ |
| New window / new tab | ⌘N / ⌘T |
| Open a folder | ⇧⌘O |
| Open the folder actions menu | ⌃⌘O |
| Open More actions | ⌃⌘M |
| Cancel reading or refreshing | ⌘. |
| Tabs 1 through 8 / last tab | ⌘1 through ⌘8 / ⌘9 |
| Find | ⌘F |
| Find selected text | ⌘E |
| Choose a find scope | ⌥⌘/ |
| Match case in Find or Global Search | ⌥⌘C |
| Find previous / next | ⇧⌘G / ⌘G |
| Show or hide find results | ⌥⌘G |
| Previous / next page of results | ⌃⌘[ / ⌃⌘] |
| Find a line number command literally | ⌥↩ |
| Global search | ⇧⌘F |
| Stop or rerun a global search | ⌃⌘R |
| Open in editor | ⇧⌘E |
| Review recent changes | ⌥⌘R |
| Follow new content | ⌥⌘L |
| Toggle source | ⌘/ |
| Reading settings | ⌘, |

## Search the document

Press **⌘F** and use the menu on the left to switch between Text and Source. Choose **Search outline only** to move your query to the sidebar. Find always treats `:12` as text. Press **⌘L**, type `12` and press Return to jump to source line 12.

Select a word and press **⌘E** or choose Find selected text from the context menu. If you select the second of three occurrences, Find shows 2 / 3. Press ⌘G for the next match or ⇧⌘G for the previous one. Selecting text in front matter and using this command switches to Source.

After typing a query, press ⌘[ to return to where you started. Press ⌘F again to select the current query for replacement.

Click the list button next to Find to see each match in context. In Text, results show the section heading or table row. The header counts as row 1. In Source, results show line numbers.

Click a result to jump to it. Press ⌘[ to go back. With the list focused, use ↑ and ↓ to move between matches and Return to focus the document. For more than 500 matches, use the page arrows or type a result number at the bottom and press Return. Press Esc to close Find.

The label next to Find shows whether you’re searching Text or Source. Text includes offscreen paragraphs, tables and code. Press ⌘/ to search link destinations and Markdown syntax in Source. Click Aa to match case.

Find in Text matches image alt text. Copying an image without alt text gives you its filename. Once a standalone image loads, its placeholder filename disappears. Small icons next to text stay on the same line. Switch to Source to search filenames and image addresses.

Search for “Equation” to locate inline and display math, or “diagram” or “Mermaid” to locate Mermaid diagrams. The Chinese interface uses “公式” and “图表”. Search directly for TeX expressions and node names to highlight the entire equation or diagram. Copying a selected equation or diagram gives you its TeX or Mermaid source.

When you switch with ⌘/, Find follows the current occurrence or the closest match if it’s hidden. Counts can differ between views. Selections of any length carry over when the text and positions match exactly.

When another editor saves the file, Find tries to keep the same occurrence selected. Ordinary selections on unchanged lines move with the text when their position can be verified. Switching back to an unchanged tab restores your text selection. Text and front matter have separate selections. If both contain a selection when the file changes, press Escape in each area or collapse front matter and clear the text selection to see the latest version.

If a file changes while you drag, the toolbar shows “Document updated”. After you release the mouse, you can still copy the original text. Show selection and Refresh now appear below the document. If you see “Reading latest version…” after another save, you can still copy the selection. Refresh now becomes available when the latest version is ready. Press Escape to clear the selection and read the latest version.

When a selection includes markup or other text unique to one view, switch back to recover and copy it. Press Escape or select new text to discard the saved selection. If a file update is waiting, click Show selection to return to the original position. Press ⌘R to reload from disk immediately.

While the counter reads “1 / …”, you can read the first match. Press ⌘G or ⇧⌘G to move forward or back, then Esc to return to reading.

## Reading settings

Use the type controls in the toolbar to change the font, line height, page width and theme. Press ⌘+ to zoom in or ⌘0 to reset the size. The text follows the window width by default. To limit the reading width, turn off “Use full reading width” and adjust the slider. Source always uses the available width.

## Copy and edit

Click in the text to set a starting point. Hold Shift and press ↑ or ↓ to select by line. On a short line the selection stops at the end, then returns to the original horizontal position on a longer line. Use Shift with ← or → to set a new position before continuing up or down.

Double-click to select a word or triple-click to select a paragraph. Hold the last click and drag to extend the selection by whole words or paragraphs. Drag back across the starting point to keep the original word or paragraph selected.

Press ⌥⇧← or ⌥⇧→ to extend or shrink the selection by one word. The starting paragraph determines the direction. At the start of a right-to-left paragraph, press ⌥⇧← to select the first word.

Press ⌘A and ⌘C in the reading area to copy all text. Choose Copy original Markdown in the Edit menu to keep the markup.

```swift
let book = "Leafglide"
print("Hello, \(book)!")
```

Documents are read-only. Press **⇧⌘E** to choose an external editor. Check “Remember this editor in Leafglide” to open it directly with the same shortcut next time. Leafglide refreshes after you save and tries to keep your place. If the passage was deleted or several passages are identical, the restored position may be approximate.

For a one-time change, use File → Choose another editor and leave the checkbox clear. Select File → Forget saved editor to return to the picker each time. These choices leave Finder’s default application unchanged.

You can also choose an app in Reading settings → General → External editor or select Ask every time. Setting a preference won’t open a document. If the preference fails to save, choose Retry in General.

If the editor fails to open, click Choose another. You can cancel while Leafglide locates the app. Once macOS receives the request, Stop waiting lets you continue reading. The editor may still open later.

Press **⌥⌘L** or choose **Follow new content** from **More actions** to jump to the end and read along as the document grows. Scrolling up, choosing a heading or search result, following a footnote or going back within the document pauses following.

The bottom bar shows **Updated while paused** when the file changes. Click **Resume at end** or press **⌥⌘L** to continue. Close the bar to stop following. This setting applies only to the current document in this tab.

Rapid saves are grouped. Appended text appears in batches. If an editor keeps rewriting earlier text, the next complete version may appear when writing pauses. Selecting or copying text keeps the current version in place.

## Review external changes

After an external save, click Changes next to the filename or press **⌥⌘R**. Minus signs mark the previous text and plus signs mark the new text. Choose Show in source to visit an edit, then press ⌘[ to return. For a deletion, you can jump to the removal point in the new file.

With a selection active, you can compare versions before refreshing. Choose Keep selection to continue copying or Refresh now to clear the selection and display the new version. If the file changes again, choose Show latest.

Each tab remembers its latest summary in memory. The comparison survives tab switches while the file is unchanged and clears when you close the tab. Nearby edits can be grouped into up to 12 ranges with a short excerpt for each.

## Read footnotes

Click a superscript number to visit a footnote. Click the number at the start of the note to return to the reference you followed. Repeated references share a number. Each tab remembers the last 100 distinct notes you visited. If you scroll directly to a note without a saved return position, its number takes you to the first reference. After a save, you can still return to the original reference if Leafglide can verify its line is unchanged, even when the note number changes.

## Diagrams and formulas

Click a diagram to enlarge it. Diagram labels can include URLs as text. If rendering fails, select the message and press ⌘C to copy it. Line numbers in restriction messages count from the first line of Mermaid source. Choose View source to inspect the original text or Copy source to copy the entire diagram source. Choose Retry after a timeout or pause.

When several inline formulas fail to render, match their circled numbers to the TeX below. View source takes you to the first formula in this group. Right-click a number and choose View formula source to go directly to that formula. Copying the group includes the full TeX without the numbers.

Click a formula to zoom in. Right-click and choose Copy TeX for its source. Right-click the surrounding text and choose Copy formulas in paragraph to get all expressions in the paragraph in source order, one per line, including offscreen formulas. In a table, use Copy formulas in cell for just that cell.

## Collapsed sections and HTML

Click a summary to show or hide a section. Find expands the sections containing a match. Select All includes collapsed text when you copy. Switch to source view to inspect tags and image URLs.

Links in project documentation can lead straight to an API entry or table cell. Leafglide expands any sections hiding the destination. Press **⌘[** to go back or **⌘]** to go forward. If the target is missing, choose **Find in document** in the message to search for its name. Dismiss the message to keep your current search.

To read a reference alongside your original document, **⌘-click** a link within the document or to another local Markdown file. The destination opens in a new tab on the right. Press **⌘W** to return to your selection and search results. Web links still open in your browser.

Local links can use relative paths, absolute paths or `file:///…` URLs. Click a Markdown link to read the document in Leafglide. Click a local PDF, image or other common attachment to open it in its default app. Right-click to choose Open With… or Reveal in Finder. Folders, scripts and unsupported items are revealed in Finder.

Hover over a link for half a second to see its label and destination. Email, phone and text links use your default apps. Review the app and address before opening other apps or connecting to servers. If you allow links in this tab, that choice applies to the same scheme and app until the document changes. Server links such as SMB and FTP always ask. Press Esc to cancel.

If a link fails to open, copy the original address from the message. Remote `file://server/path` links, scripts and embedded data can only be copied.

Right-click a link and choose **Copy Link Text** for its visible label or **Copy Link Address** to keep the relative path and fragment.

Switch to source view to find or copy HTML comments. Comments in code examples remain visible in the text view.

Scripts, styles, and HTML tables appear as source text. Nesting more than 80 levels of collapsible sections triggers a complexity warning. Use an external editor to reduce nesting or split the document into smaller files.

## Long lines and wide tables

Code appears first, then syntax colors are added for Swift, Rust, Python, JavaScript, TypeScript, JSON, Bash and Go. Blocks over 256 KiB or 10,000 lines and unrecognized languages stay plain. You can still search, select and copy the entire block.

Very long lines wrap visually in code and source view. Copying keeps the original indentation and line breaks. The table header shows the number of data rows and columns. Scroll sideways with a trackpad, click the header arrows, or press ⌥← / ⌥→ in the reader. Find reveals the matching cell. Open the Copy table menu. Choose Copy for spreadsheets (TSV) to paste into Excel or Numbers, or Copy as Markdown table for use in another Markdown document.

## Accessibility navigation

Use Full document in the reading area to select text, including paragraphs outside the window. In the VoiceOver rotor, browse headings, links, images and tables. Depending on the document, you can also browse Table rows, Code blocks, Equations and Diagrams. Type in the rotor to narrow the results.

In a table, use accessibility actions to move between rows and columns or copy a cell or row. Cell help includes the row, column and column heading. Equations offer Copy TeX. Diagrams offer View source and Copy diagram source. In read-only source mode, navigate by source line or press ⌘F.

## Enlarge or retry images

Click an image or diagram to open the current preview. A sharper version replaces it when ready. Double-click to see detail and double-click again to fit. Drag or use the arrow keys to pan. Press Esc to close the preview.

Use ⌘+ and ⌘− to zoom, ⌘9 to fit and ⌘0 to return to 100%. At 100%, one original image pixel maps to one screen pixel. The toolbar flags downsampled previews of very large images, where fine detail may be lost. Zooming the image leaves the document text size unchanged.

If an image is missing, check the filename and message. Restore or repair the file, then click **Retry**. Use **View source** to check the reference. You can locate a local SVG in Finder.

### Remote images

External images are off by default. The bar above the document counts blocked images and sites. **Load remote images** allows the listed HTTPS sites for this document. To choose individual sites, click **Choose sites…** or the site name beside a blocked image. After dismissing the bar, use **More actions → Remote images…** to review or revoke access.

- **Allow for document** applies to this file in this tab until you navigate to another file, close the tab, or quit. HTTP is unencrypted and always requires this per-site choice.
- **Always trust** allows the HTTPS site in other documents. Subdomains and nonstandard ports require separate permission. Under **Reading settings → General → Remote images**, choose **Manual**, **Trusted sites only**, or **All HTTPS sites**. Expand **Trusted sites** to add or remove hosts such as `images.example.com` or `images.example.com:8443`.

Image servers receive your network address when images load. Finder Quick Look never loads remote images.

## Moved files and folder access

- If a file disappears or becomes unreadable, choose **Save As…** to save the full Markdown from the last readable version. Once the new file loads, it opens in the same tab with your reading position and selection intact. If you cancel or the save fails, the original text stays visible. You can also choose **Copy source** to copy the Markdown to the clipboard.
- Returning to the tab checks the disk first. If the read fails, a copy may still be available in memory. Save or copy important text promptly. Closing the tab, clearing the cache or running low on memory can discard that version.
- If a file moves, you can still copy the displayed text. Choose **Locate…** and select the file at its new location. After a successful read, the same tab restores your reading position and watches the new file. Canceling or choosing an unreadable file leaves the original tab intact.
- If an image says **Read access required**, use **Show in Finder** or **Copy path** to check its location. Choose **Allow folder access…** to open the image’s folder in the picker. Check the path and choose **Allow and retry** to reload the image.
- For a relative link, use **Allow folder…** and choose only the directory containing the required items. Retry the link if needed.
- **Forget folder grants** under Reading settings → General closes folder trees in all windows and forgets their directories. Open documents and individual file grants remain available. You can clear the recent list separately.

## Quick Look in Finder

Choose **Leafglide → Default app & Quick Look…** and click **Set as default** next to **Markdown files**. macOS may ask you to confirm each group separately. Cancelling stops further requests and keeps changes you already confirmed.

Expand **Set by file extension** under **Markdown files** and use the menu on each row to choose an app. Leafglide reads `.md`, `.markdown`, `.mkd` and `.mdown` the same way. Extensions in the same row change together. This leaves `.txt` files alone.

Choose Quick Look settings and enable Leafglide under Quick Look.

Select a file in Finder and press Space. Click Open with Leafglide at the top right to keep reading. If another application is the default, choose File → Open With → Leafglide in Finder. Quick Look renders diagrams and equations when possible and shows source if rendering fails or exceeds the preview budget. The extension has the network client entitlement for WebKit. It renders Mermaid using a bundled script and blocks external connections and navigation from the page.

Scroll through large files or drag the vertical scrollbar to jump. For files over 1 MiB and complex documents, Quick Look loads content on demand and estimates scroll positions. Very long lines and complex content may appear as source. Tables, code and references can look different across loading boundaries.

Leafglide loads UTF-8 documents larger than 32 MiB on demand. Scroll positions are approximate. You can follow outline entries and search results as they appear. Press ⌘F to search the current view, ⌘/ to switch between text and source, or Esc to close Find and stop scanning.

Press ⌘A then ⌘C in the reader to copy the whole document. Choose Copy original Markdown to keep the markup, or More actions → Save As… to save the current view as text. Leafglide warns about memory use before copying files over 512 MiB. Search and copy in reading mode follow the section layout, so complex content across section boundaries may differ from a full parse.

If the file is unavailable, restore the original file or its read permission, then click Retry. You can also press Return when the preview text has keyboard focus. Switching files or closing the preview cancels the previous request.

In a narrow window, Quick Look reduces the space between columns. If a row still needs to wrap, vertical lines (`│`) separate the cells and continuation lines are indented. When you copy the cells into a spreadsheet, their values stay separated by tabs.

Quick Look shows up to five local thumbnails when access is available. Remote images, missing files and images over budget keep their alternative text and a brief explanation. When long lines are split for display, copying uses plain text and omits the extra line breaks.

If Space shows raw text or a different preview, launch Leafglide once, then search for Quick Look in System Settings and check whether the Leafglide extension is enabled. macOS may select another Markdown preview extension. Finder’s Open With setting is independent of that choice.
