# Novrin Slides for Mac: first version

Presentations for somebody who is not technical: pick a theme, write, show. It opens and saves PowerPoint files without any foreign library.

## Safety rules

These come before every feature. When a rule and a feature disagree, the feature goes.

1. **Saving never leaves half a file.** The new contents go to a hidden file next to the old one, are sent to the disk, read back and compared, and only then swapped with the old one in a single step.
2. **Only the file that was read is replaced.** The app remembers the contents it read or wrote last (a SHA-256). When something else is there at the moment of the swap, the swap is taken back and the app asks.
3. **A damaged or newer file is never written to.** It does not open, and the app says what is wrong. A file of ours with unknown things in it opens as a new, unnamed presentation.
4. **Work is saved by itself**, at most two seconds after a change: into our own file, or into a safety copy while there is none. Writing itself can take longer with many large pictures.
5. **A PowerPoint file is never written by itself.** Changes go into the safety copy until the user saves. When the file holds something Slides would lose, the first ⌘S names all of it and asks; saving as a Novrin presentation is the first choice. It asks again after the file was read anew.
6. **What Slides writes as PowerPoint, it has read back first.** The new file is read again by the same reader and compared with the presentation. When anything is different or lost, nothing is written and the app says what.
7. **The file as it was when opened is kept** in `Earlier versions`, before the first change goes into it. The newest 60 are kept.
8. **After a crash the safety copies open again.** One is removed only when its contents are safe somewhere else. One that cannot be read is moved to `Unreadable`.
9. **Save As over an existing file** puts the old one in the Trash. Where there is no Trash, it is refused.
10. **Closing never loses anything silently**, and **everything can be undone**, also deleting slides and changing the theme.
11. **Esc always ends the presentation.** So do the end of the last slide, the loss of its screen, and closing its window. The key is looked at before anything else in the window gets it.
12. **Files come from strangers.** See the limits below. Nothing in a file is ever run, nothing outside the file is ever loaded, and the app never uses the network.

## The model

Lengths are points (1/72 inch), y goes down. A new slide is 960 × 540, which is PowerPoint's 13.33 × 7.5 inches.

| Type | Is |
|---|---|
| `Deck` | size, theme, slides, pictures, and the title, author and so on of a PowerPoint file |
| `Theme` | twelve colours, two fonts, a background, things drawn behind every slide, the look of free text, and layouts |
| `Layout` | places (`Place`) for title, text, picture; and its own background and things behind |
| `Slide` | a layout, items from back to front, notes, hidden or not, a transition, and its own background |
| `Item` | text, shape, line, picture, table or chart; with a frame, a turn, filling, line, groups, and the place it belongs to |
| `RichText` | paragraphs with runs. What a run or paragraph does not say comes from the place, or from the theme |
| `Colour` | a colour of the theme, lighter or darker, or a fixed one |

**Changing the theme** changes the colours, fonts, backgrounds and layouts of all slides. An item that stands exactly in its old place moves to the new one; one that was moved by hand stays. Fixed colours and sizes chosen by hand stay.

**Six themes**: Daylight, Midnight, Paper, Forest, Sunrise, Slate. **Layouts**: title, title and text, two columns, picture, section, title only, empty.

**Text** that is too long for a place is drawn smaller, down to 40 %. A text box grows instead.

## File format, version 1

`.novrinslides` is a ZIP file with

- `presentation.json`: UTF-8 JSON with `"format": "novrin-slides"`, `"version": 1` and `"deck"`, and
- `pictures/<id>`: the pictures as they were added: PNG, JPEG, GIF or TIFF. The id is the first 32 letters of the SHA-256 of the contents, and is checked.

```json
{
  "format": "novrin-slides", "version": 1,
  "deck": {
    "width": 960, "height": 540, "properties": {"title": "Garden plan"},
    "theme": {"id": "daylight", "name": "Daylight", "colours": ["#FFFFFF", "…"], "headFont": "Avenir Next", "bodyFont": "Avenir Next",
              "background": {"stops": [{"at": 0, "colour": "paper"}], "angle": 0}, "behind": [], "free": ["…"], "layouts": ["…"]},
    "slides": [{
      "id": "s1", "layout": "content", "notes": "Say hello", "isHidden": false, "transition": "fade",
      "items": [{
        "id": "a", "kind": "text", "place": "title", "x": 60, "y": 40, "width": 840, "height": 80, "turn": 0, "flipX": false, "flipY": false,
        "form": "rectangle", "adjust": [], "groups": [], "about": "",
        "box": {"anchor": "bottom", "left": 7.2, "top": 3.6, "right": 7.2, "bottom": 3.6, "fit": "shrink", "wraps": true},
        "text": {"paragraphs": [{"style": {"level": 0}, "runs": [{"text": "Hello", "style": {"bold": true}}]}]}
      }]
    }]
  }
}
```

- **`version`** goes up with every change to the format, also when only a field is added. A program that knows only version 1 must not write a file with a higher one.
- **Colours** are text: a name of the theme (`paper`, `ink`, `paper2`, `ink2`, `accent1` to `accent6`, `link`, `link2`) or `#RRGGBB`; then `+40` for 40 % lighter or `-25` for 25 % darker; then `@50` for half see-through. `theme.colours` has the twelve names in this order.
- **Fields that may be missing**, and then mean "as in the place or theme": all of a run's and a paragraph's `style` except `level`; `place`, `fill`, `stroke`, `picture`, `table`, `chart`, `outline` of an item; `background` of a slide and layout. All others are needed.
- **`kind`** is `text`, `shape`, `line`, `picture`, `table`, `chart`. A `line` runs from the upper left to the lower right corner of its frame; `flipX` and `flipY` turn that round.
- **`groups`** lists the groups an item is in, the outermost first. Things of one group lie directly above each other.
- All names and values are in `Model.swift`, `Theme.swift` and `Text.swift`; the JSON has exactly their fields.

**Limits**, for both kinds of files: 500 MB file, 1 GB unpacked, 64 MB for one XML or JSON part, 10,000 parts, 200 levels of XML, 1,000 slides, 2,000 things on a slide, 20,000 characters in one text, tables up to 100 × 50, charts up to 200 × 20, pictures up to 100 megapixels and 200 MB. Pictures are never unpacked larger than they are shown (3,840 points at most). A file above a limit does not open, and the app says which one.

XML with a document type or an entity is refused.

## PowerPoint files

Read and written: `.pptx`. `.pptm` opens too, its macros are named and never run, and it can only be saved as another file.

| Part | Read and written |
|---|---|
| `presentation.xml`, `docProps/core.xml` | slide size, order; title, author, subject, keywords, dates |
| `slideMasters`, `slideLayouts`, `theme` | colours, fonts, backgrounds, shapes behind the slides, places and their text looks. A second master is turned into layouts with fixed colours |
| `slides` | text boxes, about 30 shapes, free outlines, straight lines, pictures with cropping, groups, tables, charts, own background, hidden, transitions fade, push and wipe |
| `notesSlides` | the text |
| `charts` | bars (standing), lines, pie. Written with a small workbook inside, so that PowerPoint can edit the numbers |

**What is not known is named, not dropped in silence.** The reader marks every element and attribute it understands, or that means nothing for the look; everything left over is put into words and listed with the slides it is on. Examples: animations, videos and sounds, macros, SmartArt, comments, shadows and other effects, other kinds of charts, joined table cells, sections, linked pictures (which are never loaded).

**What goes without a warning**, because every PowerPoint file has it and nothing on the slides changes: names of things in the selection list, the language of texts, the mark "decorative", company and manager in the properties, the lists of fonts for single scripts and the ready-made styles in a theme (where a shape uses one, its look is kept), the master of the notes pages (a plain one is written). Places for date, footer and number are written at the foot of every layout; when a template had them elsewhere, that is named.

The strict kind of the standard (`75%` instead of `75000`, lengths such as `1in`) is read like the ordinary one. Two things in one place: the second becomes a free one with the same look. Numbers that are impossible are left out or brought within the limits.

The app only claims its own kind of file. For `.pptx` it is registered with the rank None: with any other it became the standard app for some kinds of presentations (compared before and after installing).

Fonts are named in a file but not put into it. PowerPoint on another computer shows another font when it does not have ours.

## Presenting

Only one presentation runs at a time, whatever the number of windows. A slide that cannot be drawn is tried once more and smaller; then the screen says so, and the next key goes on.

A window without a frame covers one screen; the slides are drawn once, in the screen's own pixels, and Core Animation moves them. With two screens the slides go to the second and the presenter's view to the first. The presenter's view has the current and the next slide, the notes, the time gone by and the clock. **Rehearse** shows both in ordinary windows. Transitions: none, fade, push, wipe; half a second. With Reduce Motion there are none.

Keys: → ↓ space ↩ PgDn N click: on. ← ↑ ⌫ PgUp P: back. Home, End. A number and ↩: that slide. B or . black, W or , white. Esc: end.

The screen stays awake while presenting.

## Parts

`SlidesCore` (no window, tested) and `NovrinSlides` (the app, on NovrinKit and NovrinUI).

| In Core | Does |
|---|---|
| `Model`, `Text`, `Theme`, `Themes` | the presentation as plain values |
| `Editor` | every change, picking and undo |
| `Snapping` | alignment guides |
| `Forms`, `TextArt`, `ChartArt`, `Painter` | drawing, the same for window, show, print and export |
| `Pictures` | checks and unpacks pictures |
| `Zip`, `XML` | the two containers, with their limits |
| `FileFormat`, `Keeper`, `SafetyBox` | our file, saving, and safety copies |
| `PptxReader`, `PptxWriter` | PowerPoint |
| `Export` | PDF, PNG, pages with notes |
| `Show` | where a presentation is, and what each key does |

| In the app | Does |
|---|---|
| `Desk`, `DeckModel` | the file of a window: opening, saving, safety copies, closing, export |
| `CanvasView`, `Writer` | the slide with mouse and keys, and writing on it |
| `Presenter` | the show, and its two windows |
| `Root`, `Inspector`, `Sheets`, `Thumbs` | what stands around the slide |
| `Commands` | everything the app can do, once for menu, buttons and tests |

`Zip`, `XML` and `ChartArt` started as copies from Novrin Sheets, `Keeper`, `SafetyBox` and the canvas as copies from Novrin Diagram. There is no dependency on either.

## Not in this version

In the order in which they are likely to come: cropping by hand, dragging slide things between windows, more kinds of charts and joined table cells, own themes, shadows, links that can be clicked while presenting, simple animations, sound and video, drawing and a pointer on the slide while presenting, a remote on the phone, comments, working together; Windows, Linux and the web.
