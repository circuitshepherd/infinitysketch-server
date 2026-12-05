# InfinitySketch MCP tools

77 tools, served over streamable HTTP at `/mcp`.

<!-- Generated from MCPAdapter.toolDefinitions. Do not edit by hand: run
     INFSKETCH_REGENERATE_DOCS=1 swift test --filter ToolReferenceTests -->

Every tool declares `additionalProperties: false`, so an argument a tool does not list
below is rejected by name rather than ignored. Reads work with no device connected;
authoring strokes, styling text and rendering need at least one device, because only
PencilKit can produce or rasterize stroke data.

Read [`infsketch://guide`](../Sources/InfSketchServerKit/MCP/AgentGuide.swift) first —
it carries the rules that span tools. This page is the per-tool detail.

## Documents

A `docId` is the document's id — stable across renames; `list_docs` reports it beside the name. Every document argument also takes the NAME, when no other document shares it. Writes are compare-and-swap guarded by bytes; a stale write is rejected with `docChangedDuringOp` rather than clobbering.

| Tool | Summary |
|---|---|
| [`list_docs`](#list_docs) | Every document on the server: `{id, name, sizeBytes, modifiedAt, createdAt, revision, hasContent, open}`, newest-modified first. |
| [`list_open_docs`](#list_open_docs) | What is OPEN right now, and on what. |
| [`create_doc`](#create_doc) | Creates a new document containing the InfinitySketch app's empty default content, authored by a connected InfinitySketch device. |
| [`fetch_doc`](#fetch_doc) | Ensures a document's content is available on the server, pulling it from a device that holds it if the server has only its metadata (a "content on another device" doc — see the… |
| [`replace_doc`](#replace_doc) | Replaces a document's raw bytes wholesale, keeping its id. |
| [`delete_doc`](#delete_doc) | Delete a document from the server. |
| [`merge_docs`](#merge_docs) | Merges document `source` INTO document `target` by element identity (strokes by their composite key, texts/images by id): every element of both docs survives, shared elements… |
| [`set_paper`](#set_paper) | Sets a document's paper appearance: `light` (the paper colour in light mode), `dark` (the paper colour in dark mode), and/or `transparent` (a transparent background).… |
| [`undo_last_edit`](#undo_last_edit) | Take back YOUR OWN last write to a document — the one you just made and wish you had not. |

## Strokes

Geometry is canvas space in both directions. Widths are the Properties panel's, in canvas points: `drawnWidth` (what the stroke draws) and `toolWidth` (what its tool setting draws at nominal pressure); a transform does not scale them — see `canvasInkBounds` for the true on-screen extent.

| Tool | Summary |
|---|---|
| [`draw_strokes`](#draw_strokes) | Draws one or more freehand strokes into a document, authored by a connected InfinitySketch device. |
| [`draw_dots`](#draw_dots) | Draw solid round dots — junction dots on a schematic, plotted data points, bullets, the centre of a pivot. |
| [`fill_region`](#fill_region) | Fill a closed path with a solid area — one call instead of the hundreds of closely spaced strokes you would otherwise compute yourself. |
| [`list_strokes`](#list_strokes) | Lists every stroke currently in a document — each with its id (usable with delete_strokes), geometry, and bbox/pathBounds — authored by a connected InfinitySketch device. bbox is… |
| [`get_strokes`](#get_strokes) | Reads strokes in full fidelity: every point with its size, opacity, force, azimuth, altitude, timeOffset and secondaryScale, plus the stroke's width, colour, inkType, transform,… |
| [`reshape_strokes`](#reshape_strokes) | Replaces strokes' geometry in place, keeping their identity (id), ink, z-order and width-edit history. |
| [`restyle_strokes`](#restyle_strokes) | Changes strokes' colour, width and/or ink in place; identity and geometry survive. |
| [`transform_strokes`](#transform_strokes) | Moves, scales and/or rotates strokes in place. |
| [`restore_stroke_widths`](#restore_stroke_widths) | Takes the SCALE back off the ink of strokes that were scaled, leaving them exactly where they are on the canvas. |
| [`delete_strokes`](#delete_strokes) | Deletes one or more strokes from a document by their composite stroke keys (as returned by list_strokes), authored by a connected InfinitySketch device. |

## Text

Plain text is written server-side; styled text and every listing need a connected device, because a laid-out size is UIKit-only.

| Tool | Summary |
|---|---|
| [`add_text`](#add_text) | Appends a placed-text entry to a document: a new id, the document's current colour scheme, and an identity transform/opacity. (canvasX, canvasY) is the text box's top-left corner. |
| [`edit_text`](#edit_text) | Mutates an existing placed text by id: replace its string and/or move it, or restyle it with color/fontSize/bold/italic/family (whole-field) or a `spans` array (parts of it… |
| [`remove_text`](#remove_text) | Removes a placed text entry from a document by id. |
| [`list_texts`](#list_texts) | Lists a document's placed texts, one per text — authored by a connected InfinitySketch device. |
| [`list_fonts`](#list_fonts) | The font families installed on the connected device, sorted. |

## Images

`add_image` takes a path on the machine the server runs on. There is no base64 argument — transcribing one by hand is what corrupted the image that removed it.

| Tool | Summary |
|---|---|
| [`add_image`](#add_image) | Place an image into a document. `path` names an image FILE ON THE MACHINE THIS SERVER RUNS ON — it must be absolute (a leading ~ is expanded), and the server reads it itself, so… |
| [`list_images`](#list_images) | Lists a document's placed images, one per image, as {id, bounds:[x,y,w,h] (canvas space), pinned, opacity} — authored by a connected InfinitySketch device. |
| [`remove_image`](#remove_image) | Remove a placed image from a document by its id (as returned by add_image or reported by get_selection). unknownDoc if the document doesn't exist; imageNotFound if no placed image… |

## Arrows

Arrows have no transform: their `canvasPoints` are where they are, and moving one rewrites them. Move, copy, reorder, tag and select them with the element and selection tools' `arrowIds`. Need a device with the `arrows` capability.

| Tool | Summary |
|---|---|
| [`list_arrows`](#list_arrows) | Lists a document's arrows, one per arrow — authored by a connected InfinitySketch device with the `arrows` capability (noDeviceAvailable if none). |
| [`list_arrow_presets`](#list_arrow_presets) | Lists the user's arrow style presets — app-wide on the connected device, in the order the user keeps them (built-ins: Line, Dashed line, Arrow, Double arrow, Open chevron,… |
| [`add_arrow`](#add_arrow) | Places an arrow — the same object the app's Arrow tool draws: a line through `canvasPoints` (corners; two points = straight) or through `nodes` (corner and smooth points —… |
| [`add_shape`](#add_shape) | Places a closed shape as ONE object: a `rectangle` (`canvasRect`, and `cornerRadius` for rounded corners, stored on the shape) or an `ellipse` (`canvasRect`), a `circle`… |
| [`reshape_arrow`](#reshape_arrow) | Replaces one arrow's geometry — its `canvasPoints` (corners) or `nodes` (list_arrows' shape: corner / smooth) — keeping its id, style, layer, tags and place in the stacking order. |
| [`restyle_arrows`](#restyle_arrows) | Changes the style of named arrows — a `preset`, and/or any of `startHead`, `endHead`, `startAnchor`, `endAnchor`, `drawnWidth`, `headLength`, `headAngle`, `endHeadLength`,… |
| [`remove_arrow`](#remove_arrow) | Removes an arrow from a document by id (from list_arrows). |
| [`save_arrow_preset`](#save_arrow_preset) | Saves an arrow style preset. |
| [`rename_arrow_preset`](#rename_arrow_preset) | Renames an arrow style preset. |
| [`delete_arrow_preset`](#delete_arrow_preset) | Deletes an arrow style preset (a built-in comes back with restore_arrow_presets). |
| [`move_arrow_preset`](#move_arrow_preset) | Moves an arrow style preset: to `toIndex` (0 = first), or `before` / `after` another preset (its id or name). |
| [`restore_arrow_presets`](#restore_arrow_presets) | Brings the built-in arrow presets back as they shipped (an edited one is reset where it stands, a deleted one returns at the front); the user's own presets are kept — the app's… |
| [`get_new_arrow_style`](#get_new_arrow_style) | Reads the user's NEW-ARROW STYLE — what their Arrow tool draws now, and what add_arrow's omitted fields take. |
| [`set_new_arrow_style`](#set_new_arrow_style) | Sets the user's NEW-ARROW STYLE — what their Arrow tool draws next — to `preset` (id or name) and/or the style fields given; what is not given stays — the color too with a… |

## Formulas

One LaTeX formula per object, written without `$` markers; mathematics inside a sentence is a text with `inlineMath: true` instead. Adding, editing and listing need a device with the `formulas` capability, which typesets; `remove_formula` is done by the server. Move, copy, reorder and select them with the element and selection tools' `formulaIds`.

| Tool | Summary |
|---|---|
| [`list_formulas`](#list_formulas) | Lists a document's formula objects, one per formula — measured by a connected InfinitySketch device with the `formulas` capability, which typesets each one (noDeviceAvailable if… |
| [`add_formula`](#add_formula) | Places a formula object: ONE LaTeX formula per object, typeset by the app — what its Formula button makes. |
| [`edit_formula`](#edit_formula) | Changes one formula object (list_formulas' `id`): any of `latex` (WITHOUT `$` markers), `fontSize` (points, 1–2000), `color` (light-canonical; `colorAppearance` only together with… |
| [`remove_formula`](#remove_formula) | Removes a formula object from a document by id (from list_formulas or add_formula). |

## Grids

`visible` (drawn) and `enabled` (snapped-to) are independent. `snap` is a MULTIPLIER of `spacing`, not a distance.

| Tool | Summary |
|---|---|
| [`list_grids`](#list_grids) | Lists a document's grids, one per grid, as {id, type, spacing, snap, rotation, offset, pivot, color, thickness, visible, enabled, families} — authored by a connected… |
| [`add_grid`](#add_grid) | Adds a new grid to a document, authored by a connected InfinitySketch device. |
| [`update_grid`](#update_grid) | Modifies an existing grid's supplied fields only (present-only), authored by a connected InfinitySketch device. |
| [`remove_grid`](#remove_grid) | Removes a grid from a document by its id, authored by a connected InfinitySketch device. |
| [`reorder_grids`](#reorder_grids) | Sets the draw order (z-order) of a document's grids, authored by a connected InfinitySketch device. `orderedIds` must be a full permutation of the document's current grid ids (as… |
| [`set_grid_origin`](#set_grid_origin) | Sets a grid's pivot to an EXACT canvas coordinate — the programmatic equivalent of the app's tap-to-pick-origin gesture — so the lattice passes through (canvasX, canvasY): the… |
| [`snap_points`](#snap_points) | Where could these points snap to? Returns CANDIDATES — it never moves anything, and it never decides for you. |

## Elements

Strokes, texts, images, arrows and formulas addressed by id, whatever their kind. Resolve a tag to ids with `find_elements`, then act with the id-taking tools. `batch` applies many tool calls to one document as one edit.

| Tool | Summary |
|---|---|
| [`tag_elements`](#tag_elements) | Give elements durable TAGS, so you can find your own work again later — the strokes that make up a roof, the series of markers on a plot, the text that titles a chart. |
| [`find_elements`](#find_elements) | Resolve TAGS to element ids, so you can act on them with any tool that takes ids. |
| [`list_tags`](#list_tags) | Every tag in a document, with how many live things carry it, split by family. |
| [`transform_elements`](#transform_elements) | Move, scale or rotate named strokes, texts, images, arrows (`arrowIds`) AND formulas (`formulaIds`) together — on ANY document, open or not. |
| [`reset_element_transforms`](#reset_element_transforms) | Put placed texts, images and formulas back to their ORIGINAL SIZE, unrotated and unskewed, WHERE THEY ARE — the agent door onto the app's "Reset image transforms" and "Reset text… |
| [`reorder_elements`](#reorder_elements) | Sets the z-order (draw order) of named strokes/texts/images/arrows/formulas within ONE document — bring-to-front or send-to-back, authored by a connected InfinitySketch device. |
| [`set_layer`](#set_layer) | Moves placed texts, images, arrows and formulas into the front object layer (above the strokes) or the back one (behind strokes and grids) — the app's Layer card. |
| [`set_pinned`](#set_pinned) | Sets the `pinned` flag on the named placed texts, images, arrows and/or formulas of a document. `ids` may mix their ids (as returned by… |
| [`copy_elements`](#copy_elements) | Copies named strokes/texts/images/arrows/formulas from document `source` INTO document `target`, as FRESH clones (fresh ids) — unlike merge_docs, elements are never deduped by… |
| [`batch`](#batch) | Several writes to ONE document as ONE edit: each op is an ordinary tool call (`{tool, arguments}`), run in order on a working copy of the document, and the result is written once. |

## Selection

These act on the LIVE rect-select session on a connected device, not on document bytes, and land as one undo step each.

| Tool | Summary |
|---|---|
| [`select_all`](#select_all) | Select every stroke, placed text, and placed image in the document on a connected device's live rect-select, replacing any existing selection — the agent equivalent of the user's… |
| [`select_elements`](#select_elements) | Select specific elements by id on a connected device's live rect-select, replacing any existing selection. |
| [`clear_selection`](#clear_selection) | Clear the user's live rect-select selection on a connected device, returning it to idle — the agent equivalent of tapping outside the selection or hitting Escape. |
| [`get_selection`](#get_selection) | Read the user's CURRENT live rect-select selection on a connected device. |
| [`set_reference_point`](#set_reference_point) | Place the reference point the user's live selection pivots/rotates/scales around, at the given CANVAS coordinates — the same point a manual rect-select drag drops. |
| [`transform_selection`](#transform_selection) | Transform the user's live selection exactly as a manual rect-select transform would (one undoable step). `ops` is a list of 1 to 16 operations, composed left-to-right into one… |
| [`preview_selection`](#preview_selection) | Preview a proposed transform of the user's live selection WITHOUT committing anything — the agent's scratchpad for a selection edit, the same role render_sketch's ephemeral… |
| [`duplicate_selection`](#duplicate_selection) | Duplicate the user's live selection on a connected device. |
| [`draw_selection`](#draw_selection) | Draw strokes into the user's LIVE rect-select selection AND select them, in one step. `strokes` takes the same shape as draw_strokes. |
| [`restyle_selection`](#restyle_selection) | Restyle the strokes in the user's LIVE rect-select selection — `color` (#RRGGBB/#RRGGBBAA), a width, and/or `inkType` (pen/pencil/marker/monoline), exactly as the Properties panel… |
| [`delete_selection`](#delete_selection) | Delete everything in the user's LIVE rect-select selection, exactly as the toolbar's Delete does — one undo step, canvas refreshed immediately. noSelectionActive if nothing is… |

## Reading the canvas

Read-only. `render_sketch` also renders ephemeral candidate strokes that are never written anywhere — synthesize, render, refine, then commit. `diff_docs` says what differs from a copy you kept — what the user changed.

| Tool | Summary |
|---|---|
| [`render_sketch`](#render_sketch) | Renders a region of a document, specific strokes, and/or ephemeral candidate strokes that are not written to the document — use it to preview a stroke before committing it with… |
| [`export_sketch`](#export_sketch) | Renders a document for PUBLISHING and writes it to a file — a PNG, or with `format: "pdf"` a PDF page: the paper without the grid, in the appearance you name, the content with a… |
| [`get_tool`](#get_tool) | Report the tool picker's CURRENT tool on the connected device — `isInkingTool`, and when true `inkType`, `toolWidth`, `pickerDialWidth` and `color` (#RRGGBBAA). |
| [`diff_docs`](#diff_docs) | What differs between a document and a BASE copy of it, element by element — read-only. |


---

## Documents — reference

### `list_docs`

Every document on the server: `{id, name, sizeBytes, modifiedAt, createdAt, revision, hasContent, open}`, newest-modified first. START HERE when you do not already have a docId — every other tool takes one, and this is the tool that tells you what they are. `id` is the document; `name` is its label, which two documents may share. Every tool accepts the id, or the name when no other document has it.

`open` means a device has it on screen right now, so your writes land live on the user's canvas; use list_open_docs when you want the device and capability detail as well. `hasContent: false` means the bytes live on a device rather than here — every content tool fetches those for you automatically, or call fetch_doc to pull one explicitly. An empty list means the server holds no documents at all. `createdAt` is when this server first stored the document — its creation, for one made through this server; it is ABSENT for a document the server held before it kept that record, and for one whose bytes live on a device. `modifiedAt` moves when a device merely opens the document (thumbnail, viewport): to learn whether its content changed, use diff_docs. `revision` is the document's write count — the `seq` of its last write, which only ever grows (across pauses and server restarts): if it is what you saw last time, NOTHING has been written since and there is nothing to compare; if it moved, something was written — an edit, or a device saving what it opened — and diff_docs says whether the content changed. ABSENT for a document not written since the server began keeping the count.

REPLY: an ARRAY of `{id, name, sizeBytes, modifiedAt, createdAt?, revision?, hasContent, open}`, newest first.

Takes no arguments.

### `list_open_docs`

What is OPEN right now, and on what. Read-only, no device round trip, no docId needed. Returns `{devices: {count, capabilities, kinds, preferredKind?}, openDocs: [{docId, name, seq, subscribers, openOn}]}` — `docId` is the document's id, `name` its label. `kinds` counts the connected devices by kind (`{"mac": 1, "ipad": 1}`; "unknown" for an app that does not say) and `openOn` lists the kinds that have that document open. The SERVER picks the device for a call — one that has the document open is preferred, and `preferredKind`, present when the server was started with `--prefer-device`, names the kind that is given the work first; only render_sketch and export_sketch let you ask for a kind yourself (`device`). A write's structured reply says which kind did it (`device`).

CALL THIS INSTEAD OF GUESSING WHICH DOCUMENT THE USER MEANS. The name a human says may be shared by several documents (a shared name is refused ambiguousName), or may be an older name the document no longer carries. `openDocs` is the truth: those are the documents on a user's screen, and their `docId`s are what the selection tools, and every write to an open document, will accept.

An empty `openDocs` with `devices.count == 0` means no device is connected at all (open the app with the mirror enabled, and check it points at THIS server's port). An empty `openDocs` with a non-zero count means a device is connected but has no document open — ask the user to open one; no amount of retrying will help. `capabilities` is the union of what the connected devices can do, which is what every `noDeviceAvailable` is ultimately about.

Takes no arguments.

### `create_doc`

Creates a new document containing the InfinitySketch app's empty default content, authored by a connected InfinitySketch device. REQUIRES such a device to be connected to the server — fails with noDeviceAvailable if none is, deviceTimeout if it doesn't respond in time. The document gets a fresh id; the name you give is its label. Replies with JSON {docId, name, seq}; docExists if a document already has this name.

| Argument | Type | Required | Description |
|---|---|---|---|
| `name` | string | yes | The new document's name (a label; its id is minted and returned). |

### `fetch_doc`

Ensures a document's content is available on the server, pulling it from a device that holds it if the server has only its metadata (a "content on another device" doc — see the hasContent hint in the resource list). Read-only: it promotes the document to server content but authors nothing. Call it before other tools if you want to control when the (possibly multi-second) transfer happens; otherwise the content tools fetch on demand themselves. Errors: contentUnavailable (the holding device isn't online), unknownDoc.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to fetch. |

### `replace_doc`

Replaces a document's raw bytes wholesale, keeping its id. When no document has that id or name, creates a NEW document with that name and its own id, replying with JSON {docId, name, seq} — except a reference shaped like an id, which is a stale id and is refused unknownDoc; a replace replies "replaced <id> at seq <n>". The bytes are opaque to the server — the agent owns their validity, the same trust any other writer on the network has. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `bytes` | string | yes | Base64-encoded .infsketch document bytes. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to write. |

### `delete_doc`

Delete a document from the server. The document is moved to the server's .trash directory rather than destroyed, so a mistaken delete is recoverable by hand. Server-side, no device needed. unknownDoc if the document doesn't exist. Note the server keeps NO record of the deletion: a device that still holds the document may re-advertise or re-push it, which brings it back. A device with the document currently open keeps its copy and stops syncing it.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to delete. |

### `merge_docs`

Merges document `source` INTO document `target` by element identity (strokes by their composite key, texts/images by id): every element of both docs survives, shared elements dedupe, and a same-key clash is broken by `prefer` (default "target"). `target` becomes the union; `source` is left untouched. With `into`, the union is written to a NEW document of that name (with its own id) and both inputs are left untouched (docExists if a document already has that name). REQUIRES a connected device with the mergeDocs capability — fails with noDeviceAvailable if none is connected, sourceNotFound / targetNotFound if either document is absent, and deviceFailed: <reason> if the device rejects the merge. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `source` | string | yes | The document to merge FROM (left unchanged). |
| `target` | string | yes | The document to merge INTO (becomes the union). |
| `into` | string | no | Optional: write the union to a NEW document with this name (it gets its own id), leaving both source and target untouched. docExists if a document already has this name. |
| `prefer` | string — `source`, `target` | no | Which side wins a same-key clash. Default target. |

### `set_paper`

Sets a document's paper appearance: `light` (the paper colour in light mode), `dark` (the paper colour in dark mode), and/or `transparent` (a transparent background). `light`/`dark` are #RRGGBB or #RRGGBBAA hex. At least one field is required. Light and dark are set independently (no automatic light<->dark derivation). Server-side, no device needed; applies live to an open document with no banner. unknownDoc if the document doesn't exist; invalidSpec on a bad hex colour; invalidArguments if no field is given. Unlike the colorAppearance door elsewhere on this surface, `light` and `dark` here are each the LITERAL value for that appearance — nothing is converted between them. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `dark` | string | no | Dark-mode paper colour, #RRGGBB or #RRGGBBAA. |
| `light` | string | no | Light-mode paper colour, #RRGGBB or #RRGGBBAA. |
| `transparent` | boolean | no | Whether the background is transparent. |

### `undo_last_edit`

Take back YOUR OWN last write to a document — the one you just made and wish you had not. Reaches edits made whether or not the document is open, which the user's own Undo cannot.

Only YOUR writes are recorded, never the user's own drawing, so this can never reverse their work. One undo = one tool call, the same unit the app registers, and `steps` walks further back one call at a time.

If the document changed after your write, it is MERGED rather than refused: your change is reversed and everything that happened since is kept. That path needs a connected device; an unchanged document does not. There is no redo: calling this again takes back the edit before that one, never the undo itself. History is bounded and in memory, so a much older edit answers `nothingToUndo`. If a multi-step undo fails part-way, the error says how many steps had already landed.

A change made through the user's live selection (transform_selection, duplicate_selection, delete_selection, draw_selection, restyle_selection) commits in the app and cannot be taken back here: an undo that reaches one refuses with `lastEditWasLiveSelection` rather than reverse an older write beneath it.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to undo an edit in. |
| `steps` | integer | no | How many of your own edits to take back, newest first. Default 1. |

---

## Strokes — reference

### `draw_strokes`

Draws one or more freehand strokes into a document, authored by a connected InfinitySketch device. Each stroke is a list of (x, y) points in canvas coordinates — the same space as add_text's x/y — plus optional width, color, inkType, smooth and tags fields (tags: so find_elements reaches your strokes later). Points are a POLYLINE by default (smooth: false, the default): straight segments and sharp corners, which is almost certainly what you mean. Set smooth: true to have them treated as spline knots and smoothly interpolated instead — useful for a curve given as a few sparse points; PencilKit splines THROUGH its control points, so a sparse polyline misread as knots renders as a rounded blob, not the shape you asked for. (reshape_strokes defaults smooth the OPPOSITE way — verbatim by default.) Other defaults for any stroke that omits them: inkType "pen", width 4, and a colour that FOLLOWS THE PAPER — white on a dark document, black on a light one (never a hardcoded #000000, which renders invisible on dark paper). An explicit color is always honoured exactly as given, and is LIGHT-CANONICAL — pass colorAppearance: "dark" when you picked colours for how they look on the dark canvas; the device converts them before storing, and the reply's storedColors array (one entry per created stroke, present only when the dark door was used) reports what was actually stored. The result names the seq the write was assigned, and the id of each stroke it created, in the order supplied — use those, not a bounding-box guess, to revise exactly what you just drew with get_strokes/transform_strokes/restyle_strokes/reshape_strokes/delete_strokes. REQUIRES a connected device — fails with noDeviceAvailable if none is connected, deviceTimeout if it doesn't respond in time, opInProgress if another stroke operation on this document is already in flight, and deviceFailed: <reason> if the device rejects the strokes (e.g. malformed points). Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `strokes` | array | yes | One or more strokes to draw. Passed through to the device verbatim; the item properties below are the exact field names the device decodes. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |

Each item of `strokes`:

| Field | Type | Required | Description |
|---|---|---|---|
| `canvasPoints` | array | yes | The stroke's polyline; at least 2 points. Each point is either an [x, y] pair or a rich point object. |
| `color` | string | no | Stroke colour as #RRGGBB or #RRGGBBAA hex. OMIT IT to inherit the colour of the tool the user currently has selected in the picker (see get_tool); falls back to a paper-contrasting default when no inking tool is selected. Light-canonical (the light-appearance value); see colorAppearance. |
| `drawnWidth` | number | no | How wide the stroke DRAWS, in canvas points — the ink you see, the Properties panel's Drawn width; 5 matches a 5 pt grid. Not scaled by a later transform (canvasInkBounds shows the extent on screen). OMIT IT to inherit the width of the tool the user currently has selected (see get_tool's toolWidth). |
| `inkType` | string — `pen`, `pencil`, `marker`, `monoline`, `fountainPen`, `watercolor`, `crayon` | no | The ink to draw with. OMIT IT to inherit the ink the user currently has selected (see get_tool); pen when no inking tool is selected. THEY DIFFER IN CHARACTER, not only in name, and you cannot see that from a listing: `pen` is opaque and even — reach for it for solid fills, flat colour, and anything you layer; `marker` is wide and TRANSLUCENT, so colours build where strokes overlap and whatever is underneath shows through (painting a solid area in marker leaves the paper visible between passes); `pencil` is textured; `fountainPen`, `watercolor` and `crayon` are expressive — try them and look. Each ink has a thinnest width it can draw (below it a stroke is effectively INVISIBLE), so a drawnWidth under it is raised and the reply says so. A pen whose width is CONSTANT is a monoline, and lists as one — including every pen you author with a single `drawnWidth`. Monoline is not a different rendered ink but a tool behaviour ("hold the width constant whatever the pressure"), PencilKit's archive records it as pen, and the app derives the name back from the uniform sizes, so `pen` with one width and `monoline` are the same stroke and read back as `monoline`. A pen reads back as `pen` only when its per-point `stampSize` varies. |
| `smooth` | boolean | no | How to read `points`. DEFAULT false: they are a POLYLINE — straight segments, sharp corners, which is almost certainly what you mean. Set true to have them treated as spline knots and smoothly interpolated (useful for a curve given as a few sparse points) — PKStrokePath splines THROUGH its control points, so a sparse polyline misread as knots renders as a rounded teardrop, not the shape you asked for. Note reshape_strokes defaults the OTHER way. A polyline too corner-dense to fit the 4000-point canonical budget fails loudly — send fewer points, or split the shape into several strokes. smooth: true is NOT the escape from that: it skips the budget (the verbatim path has no point cap of its own, only the message-size limit) precisely BECAUSE it does no corner work at all, so every sharp corner then comes out rounded. |
| `tags` | array | no | Durable tags for this stroke, so find_elements can reach it again later (see tag_elements). |

### `draw_dots`

Draw solid round dots — junction dots on a schematic, plotted data points, bullets, the centre of a pivot. Each dot is ONE stroke you can select, name, move, restyle or delete as a single thing.

`diameter` is what you would measure on the canvas, ink included, and defaults to 8. It is honoured exactly for any dot bigger than the ink can draw as a line; a smaller one is raised to that minimum and the reply says which.

Do NOT fake a dot with a short wide stroke: round caps at each end of a segment make a STADIUM (length + width) × width, which is visibly oval at the sizes a dot is used at. Each dot's `color` is light-canonical; pass colorAppearance: "dark" if you picked it for the dark canvas — the reply's storedColors array (one entry per created dot, present only when the dark door was used) reports what was actually stored. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `dots` | array | yes | The dots to draw. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |

Each item of `dots`:

| Field | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes | Centre x, canvas coordinates. |
| `canvasY` | number | yes | Centre y, canvas coordinates. |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Omit to inherit the user's pen. Light-canonical (the light-appearance value); see colorAppearance. |
| `diameter` | number | no | Outer diameter on the canvas, ink included. Default 8. |
| `inkType` | string | no | Default pen, which is opaque and even. marker is TRANSLUCENT, so a dot drawn with it shows a darker core where the centre and the rim overlap. |
| `tags` | array | no | Durable tags, so find_elements can reach this again later. |

### `fill_region`

Fill a closed path with a solid area — one call instead of the hundreds of closely spaced strokes you would otherwise compute yourself. The strokes are generated on the device and are ORDINARY strokes: the user can erase part of the fill, select inside it, restyle it, and it ink-adapts on a dark/light flip, exactly like anything they drew. Being strokes, a fill lies BELOW every arrow, text and formula: for a face that must cover a line, or one flat color at any size with an exact edge, place an object instead (add_shape, or add_arrow with `closed` and `filled`).

`canvasPoints` is the boundary in canvas coordinates, closed by repeating the first point (an unclosed path is closed for you). Concave shapes fill correctly, and a path that returns through itself leaves a hole rather than blocking it out.

`inkType` defaults to **pen** on purpose: marker is TRANSLUCENT and builds up where passes overlap, so a fill made from it shows the paper through. `spacingRatio` at or below 1 makes a SOLID fill (default 0.4, which overlaps by more than mere coverage so the fill stays even when the canvas is zoomed out or exported small); above 1 you get visible hatching, the distance between hatch lines being spacingRatio × drawnWidth, and `angleDeg` turns the hatch.

A SOLID fill is ONE stroke: the passes are joined into a serpentine, so you can select, name, restyle or move the filled area as a single thing. It also traces its own boundary, centred, at the same `drawnWidth` — that border is what you see at the edge. Pass `border: false` when part of your outline is construction rather than a real edge (a silhouette closed along a base line does not want that line drawn) — but note it is ALL OR NOTHING: with it off, EVERY edge shows the scalloping the round pass-ends leave, not just the construction one. Measured: a plain rectangle drawn with border:false has visibly wavy sides. If only one edge is construction, keep the border and cover that edge, or draw the edges you want yourself with draw_strokes.

A THIN FILL SHOWS STRIPES IN A SMALL IMAGE. The passes are ink, and ink thinner than about 3 points is not rendered flat below about 2 pixels per canvas point — a zoomed-out canvas, an export of a whole sheet. Measured on a 140 × 120 fill: `drawnWidth: 1` is ruled with stripes at 1.5 to 2 px/pt and a fifth too faint at 1 px/pt, however dense its passes (`spacingRatio` does not help); `drawnWidth: 3` is flat from 1.5 px/pt up, and at every scale looked at from 3 px/pt both are. So fill a face with `drawnWidth` 3 or more — and count on the ink reaching HALF ITS WIDTH past the outline you give, since the border is centred on it: draw the outline that much smaller where the edge has to be exact. The reply says so when a solid fill is thinner.

TWO HONEST LIMITS. The document still carries every stroke, so a large fill is genuinely large — the reply tells you how many were made, and past 4 000 passes the call fails and names the spacing that would fit rather than handing back a half-filled shape. And a fill does not RESHAPE: move, scale, rotate and restyle all take the fill and its border together, because they are one stroke, but changing the boundary to a different SHAPE does not re-fill it. You hold the outline, so give the fill a `name` and reshape it by deleting it and filling the new outline under that same name. `color` is light-canonical; pass colorAppearance: "dark" if you picked it for the dark canvas — the reply's storedColors array (one entry per pass/border stroke, present only when the dark door was used) reports what was actually stored. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `canvasPoints` | array | yes | The boundary, in canvas coordinates; at least 3 points. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `angleDeg` | number | no | Direction of the passes; 0 is horizontal. |
| `border` | boolean | no | Trace the boundary, centred on it, at drawnWidth. Default true — it covers the scalloped edge the round pass-ends leave. Set FALSE when part of your boundary is CONSTRUCTION rather than a real edge: a mountain silhouette closed along a base line does not want that base line drawn across the picture. |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Omit to inherit the user's pen. Light-canonical (the light-appearance value); see colorAppearance. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |
| `drawnWidth` | number | no | How wide each pass and the border DRAW, in canvas points (the Properties panel's Drawn width). Omit to inherit the user's pen. A hatch's spacing is spacingRatio × this. |
| `edge` | string — `centered`, `inside` | no | Where the ink ends. "centered" (default): border and pass ends are centred on canvasPoints, so the ink reaches half a drawnWidth past it. "inside": the region is first shrunk by half a drawnWidth, so the ink ends ON canvasPoints — a face filled with wide passes (drawnWidth 3 or more renders flat at any scale) then stays inside its outline. Its OUTWARD corners come out rounded by half the width, since a round pen cannot reach into a corner (a sharp-cornered face is add_shape's). A region narrower than drawnWidth has nothing left inside and is refused. |
| `inkType` | string — `pen`, `pencil`, `marker`, `monoline`, `fountainPen`, `watercolor`, `crayon` | no | Defaults to pen, which is opaque and even. A constant-width pen IS a monoline and lists as `monoline` (the app derives the name from the uniform sizes; PencilKit's archive records it as pen), so a fill lists as `monoline` whichever of the two you ask for. |
| `spacingRatio` | number | no | At or below 1 a solid fill (default 0.4; lower is denser); above 1 hatching, lines spacingRatio × drawnWidth apart. |
| `tags` | array | no | Durable tags for the filled area, so you can find it again with find_elements after this call's ids are gone — which is how you reshape a fill: delete it and fill the new outline under the same tag. A hatched fill gets them too: it is several strokes, and a tag is a set. |

### `list_strokes`

Lists every stroke currently in a document — each with its id (usable with delete_strokes), geometry, and bbox/pathBounds — authored by a connected InfinitySketch device. bbox is the INK box (renderBounds: cap + antialias bleed, so it reads WIDER than what you placed — e.g. pins placed 80 pt apart show a bbox around 86); pathBounds is the box of the stroke's points — what you actually placed. Use pathBounds to verify geometry you positioned.

TWO WIDTHS, the Properties panel's own, both in canvas points: `drawnWidth` is how wide the stroke draws at its widest, pressure and all (the panel's Drawn); `toolWidth` is how wide its tool setting draws at nominal pressure (the panel's Tool, only ever a width the dial can set) — equal for a stroke drawn at even pressure within the dial's range, which covers what you author. restyle_strokes SETS either, so one read and written back leaves the stroke as it was. Neither includes a transform the stroke carries, while its coordinates DO — a stroke scaled up by 3 reports tripled bounds and unchanged widths, and draws three times wider. To match a new stroke to such a one, call get_strokes for its `localToCanvasTransform` (width × its scale is what you see), or restore_stroke_widths it first.

This tool does not report grids — render_sketch's metadata does, including each grid's id (what snap_points' gridIds and transform_strokes' snapTo refer to). REQUIRES a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. Returns the device's listing verbatim as text; this call never writes to the document. A stroke drawn by hand with an ink outside pen/pencil/marker (fountain pen, watercolour, crayon…) lists under that ink's name but cannot be re-drawn with draw_strokes, whose inkType enum covers only the four names above. `inkType` is the ink the stroke IS: a pen whose width is constant lists as `monoline` — every pen authored with one drawnWidth, and every monoline the user drew — the same name the user's Layers panel shows (PencilKit's archive records monoline as pen; the app derives it back from the uniform sizes).

REPLY: an ARRAY of `{id, canvasInkBounds, canvasPathBounds, color, inkType, drawnWidth, toolWidth, pointCount, tags}`. `canvasInkBounds` is the INK's extent (cap and antialias included) and `canvasPathBounds` is the control points' box — use the latter to verify placement, the former for true on-screen size. `color` is the stored LIGHT-CANONICAL hex; on a dark document what you SEE is its conversion, not this value.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to list strokes from. |
| `fields` | array | no | Only these fields of each entry, e.g. ["id", "text", "canvasBounds"]; `id` is always kept. Omitted: every field. |
| `ids` | array | no | Only these elements (their ids). Omitted: every element. |
| `match` | string — `any`, `all` | no | With `tags`: `any` (default) — at least one of them; `all` — every one. |
| `tags` | array | no | Only elements carrying these tags (see `match`). With `ids` as well, an element must satisfy both. |

### `get_strokes`

Reads strokes in full fidelity: every point with its size, opacity, force, azimuth, altitude, timeOffset and secondaryScale, plus the stroke's width, colour, inkType, transform, bbox and pathBounds. Point x/y are CANVAS coordinates — the stroke's transform is ALREADY applied to them, so they are the coordinates you see in render_sketch and the ones transform_strokes moves in; the returned transform array is informational, never something you apply yourself. bbox is the INK box (it includes cap and antialias bleed, so it reads wider than what you placed); pathBounds is the box of the stroke's points — use pathBounds to verify geometry you positioned. width is the stroke's peak stamp width — the quantity restyle_strokes' width sets — and is NOT scaled by the transform, so a scaled stroke renders proportionally wider than its width says (bbox and render_sketch show its true extent). Field names are symmetric with draw_strokes/reshape_strokes, so a fetch → alter → put-back needs no translation and loses nothing: handing the points straight back to reshape_strokes (whose smooth defaults to true — verbatim) changes nothing at all. Nothing is capped or decimated by the server — use list_strokes' pointCount to price a fetch first, and maxPoints if you want a guard of your own; a request over that guard fails with pointBudgetExceeded(<actual>), naming the real total. Note: `inkType` is the ink the stroke IS — a pen whose width is constant reports `monoline` (the same name the user's Layers panel shows), whichever name it was drawn or authored under; PencilKit's archive records monoline as pen and the app derives it back from the uniform sizes. This tool does not report grids — render_sketch's metadata does, including each grid's id (what snap_points' gridIds and transform_strokes' snapTo refer to). Read-only.

REPLY: an ARRAY of `{id, canvasPoints, canvasPathBounds, localToCanvasTransform, color, inkType, drawnWidth, toolWidth, pointCount}`. NOTE there is no `canvasInkBounds` here — only list_strokes reports it. `color` is the stored LIGHT-CANONICAL hex; on a dark document what you SEE is its conversion, not this value.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to read strokes from. |
| `ids` | array | yes | Composite stroke ids, as returned by list_strokes or draw_strokes. |
| `maxPoints` | integer | no | YOUR OWN budget guard, not a server limit: fails with pointBudgetExceeded(<actual>) if the request's total point count exceeds this. Omit for no limit. |

### `reshape_strokes`

Replaces strokes' geometry in place, keeping their identity (id), ink, z-order and width-edit history. Points are CANVAS coordinates — the same space get_strokes returns and render_sketch shows — so you straighten a stroke by naming the canvas coordinates you can SEE, and it lands exactly there: the stroke's transform is preserved and accounted for on your behalf (never re-applied on top of your points). Handing back the exact points get_strokes gave you changes nothing. Points are used VERBATIM by default (smooth: true — the OPPOSITE of draw_strokes' default), because a reshape may be handing back a stroke a HUMAN drew, and re-sampling it would flatten their curve. Pass smooth: false to read them as a polyline with sharp corners instead. Attributes you OMIT on a point are resampled from the ORIGINAL stroke along the new path — so straightening a wobbly line with plain [x, y] pairs keeps its pressure taper. Supply attributes explicitly to override that. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `strokes` | array | yes | One or more strokes to reshape by id. |

Each item of `strokes`:

| Field | Type | Required | Description |
|---|---|---|---|
| `canvasPoints` | array | yes | The new polyline; at least 2 points. Each point is either an [x, y] pair or a rich point object. |
| `id` | string | yes | The id of the stroke to reshape. |
| `smooth` | boolean | no | DEFAULT true here (the OPPOSITE of draw_strokes): the points are used verbatim, because a reshape may be round-tripping a stroke a HUMAN drew and canonicalizing it would sharpen turns they drew round (and break the exact get_strokes round-trip). Pass false to read them as a polyline with sharp corners — that path canonicalizes, and fails loudly if the polyline is too corner-dense for the 4000-point budget. Dropping back to the verbatim default is not an equivalent escape from that failure: verbatim has no point budget only because it does no corner work, so the corners render rounded. |

### `restyle_strokes`

Changes strokes' colour, width and/or ink in place; identity and geometry survive. At least one of color, drawnWidth, toolWidth or inkType must be supplied. The two widths are the app's Properties panel's own, in canvas points, and list_strokes/get_strokes report both: `drawnWidth` makes each stroke DRAW exactly that wide at its widest (the panel's Drawn) — even past what the drawing tool's slider can reach, within what the ink can draw; `toolWidth` re-inks each stroke as if drawn with the tool setting that draws that wide at nominal pressure, KEEPING its own pressure (the panel's Tool, and what its palette presets do). Give at most one of the two. When a stroke does not land on the width asked for (below the ink's thinnest, above its widest), THE REPLY SAYS SO, naming what you asked for, what it became and the ink's range. An ink-only restyle (no width) preserves the stroke's thickness. A colour-only restyle changes nothing else. One user-visible cost, worth knowing before you restyle a stroke the user has never width-edited: the app can afterwards restore that stroke's original width only APPROXIMATELY, because the tool-slider value the user drew with is not recorded anywhere and cannot be recovered from the stroke (a colour-only restyle, and any stroke the user HAS width-edited, are unaffected). An omitted `inkType` keeps the ink the stroke IS: a constant-width pen is a monoline, so a width-only restyle of one lands uniform rather than taking on its recorded pressure, and lists as `monoline` afterwards (PencilKit's archive records monoline as pen; the app derives it back from the uniform sizes). `color` is LIGHT-CANONICAL — pass colorAppearance: "dark" if you picked it for the dark canvas; the device converts it before storing, and the reply's storedColor reports what was actually stored. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | Composite stroke ids, as returned by list_strokes or draw_strokes. |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Light-canonical (the light-appearance value); see colorAppearance. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |
| `drawnWidth` | number | no | How wide each stroke should DRAW at its widest, in canvas points (> 0) — the Properties panel's Drawn width, as list_strokes reports it. Lands exactly, past the tool slider's range too, within what the ink can draw; outside that, the nearest end, reported. |
| `inkType` | string — `pen`, `pencil`, `marker`, `monoline`, `fountainPen`, `watercolor`, `crayon` | no | Note: a constant-width pen IS a monoline and lists as `monoline` — PencilKit's archive records monoline as pen, and the app derives the name back from the uniform sizes. |
| `toolWidth` | number | no | The width of the TOOL SETTING to re-ink with, in canvas points (> 0): what that setting draws at nominal pressure — the Properties panel's Tool width, and get_tool's toolWidth. Each stroke keeps its own pressure, so a lightly drawn stroke stays lighter than one drawn hard. |

### `transform_strokes`

Moves, scales and/or rotates strokes in place. The strokes keep their identity (ids), their points and their z-order — only their placement changes. canvasTranslate and canvasAnchor are CANVAS coordinates: the same space get_strokes' points, list_strokes' bbox and render_sketch are quoted in. Scale and rotate act about canvasAnchor, which defaults to the centre of the ids' union bounding box. TO SNAP, pass snapToGrid: true, or snapTo, or both — EITHER ONE alone means "snap" (naming a target IS asking to snap), and the whole SET is then shifted rigidly (never additionally scaled or rotated) so the anchor lands on a lattice point. WITHOUT snapTo, that lattice is the nearest line across ALL of the document's ENABLED grids — so the FINEST enabled grid wins, and that grid is usually INVISIBLE (see render_sketch's metadata for every grid's visible/enabled flags and lattice); this stays the default because it's the app's own pen behaviour, but it is easy to land a schematic between the lines a human can see. Use snap_points first to see what's actually near your anchor, then pass snapTo to name the grid (and optionally which of its line families — one family constrains a single direction, e.g. a wire's y-coordinate while its x-coordinate stays put) you actually mean; with no enabled grid (and no snapTo), snapToGrid is a no-op. A snap alone, with no translate/ scale/rotate, is a legal request. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | Composite stroke ids, as returned by list_strokes or draw_strokes. |
| `canvasAnchor` | array | no | [x, y]. Defaults to the centre of the ids' union bounding box. |
| `canvasTranslate` | array | no | [dx, dy] in canvas points. |
| `rotate` | number | no | Degrees about the anchor; positive = clockwise on screen. |
| `scale` | array | no | [sx, sy] about the anchor; non-zero. |
| `snapTo` | object | no | Which grid to snap to — AND, on its own, a request TO snap: snapToGrid need not also be set (passing snapTo without it snaps to this target; it is not ignored). WITHOUT snapTo, snapToGrid takes the nearest line across ALL enabled grids — so the FINEST grid wins, and that grid is usually INVISIBLE, which will pull your drawing between the lines a human sees. Name a grid (ids from render_sketch's metadata, or snap_points' candidate parents), and optionally only some of its families, to snap to what you mean. |
| `snapToGrid` | boolean | no | Land the anchor on the nearest lattice point, shifting the whole set by that one delta. Without snapTo the lattice is ALL of the document's ENABLED grids (the finest, usually invisible, one wins); no enabled grid = no-op. NOT required when you pass snapTo — a snapTo alone already snaps. |

### `restore_stroke_widths`

Takes the SCALE back off the ink of strokes that were scaled, leaving them exactly where they are on the canvas. Scaling a stroke (here or by the user dragging a selection) scales its INK THICKNESS along with its geometry, because the scale lives on the stroke's transform and PencilKit scales stamp size with it — so a shape scaled up by 3 is drawn with lines 3x fatter. This restores the drawn thickness while every point stays put; it is the same operation as the app's "Restore original stroke widths" menu item. Nothing else changes: ids, points, z-order, colour and ink all survive, and the stroke's width-edit history is left alone. AFTERWARDS the strokes' localToCanvasTransform (get_strokes) has changed — its scale is now 1, or it is identity for a stroke that was scaled unevenly — so re-read rather than reusing a cached one; canvasPoints and canvasPathBounds are unaffected. A stroke that carries no scale is LEFT ALONE and counted in the reply, not an error, and when that is true of every id given, NOTHING IS WRITTEN AT ALL (the reply says "no change" and quotes no seq). drawnWidth is not touched — to change the drawn thickness itself, use restyle_strokes. ARROW ids work too: an arrow whose `keepsWidth` is false was thickened or thinned by a scale, and this sets its drawnWidth back to list_arrows' `unscaledWidth` (heads and dashes, in widths, follow); an arrow never scaled is reported unchanged. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | Composite stroke ids, as returned by list_strokes or draw_strokes, and/or arrow ids from list_arrows. Ids that carry no scale are accepted and reported back as unchanged. |

### `delete_strokes`

Deletes one or more strokes from a document by their composite stroke keys (as returned by list_strokes), authored by a connected InfinitySketch device. REQUIRES a connected device — fails with noDeviceAvailable if none is connected, deviceTimeout if it doesn't respond in time, opInProgress if another stroke operation on this document is already in flight, and deviceFailed: <reason> if a key doesn't match any stroke. The result names the seq the write was assigned. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | The composite stroke ids to delete, as returned by list_strokes. |

---

## Text — reference

### `add_text`

Appends a placed-text entry to a document: a new id, the document's current colour scheme, and an identity transform/opacity. (canvasX, canvasY) is the text box's top-left corner. Give color/fontSize/bold/italic/family to style the WHOLE label, or a `spans` array to style parts of it independently (e.g. a subscript). A whole-field style is the base each span overrides. Styling needs a connected device; plain text does not. Returns the new text's id so you can edit it. Colours: #RRGGBB(AA), light-canonical (see colorAppearance to author for the dark canvas). Font families come from list_fonts — call it before setting a `family`; without one the text is in Inter, the font the app bundles, at 17 pt unless `fontSize` says otherwise, and is the same on every device. `anchor` picks the point of the box that stays put as the text grows, as the app's anchor grid does (needs a device). `wordWrap` / `wrapWidth` wrap it at a fixed width and `layer` puts it in front of or behind the strokes (both need a device). Formulas: write the LaTeX between `$…$` and set `inlineMath: true` (omitted, the new text takes the document's own default); the write does not report whether a formula typesets — render_sketch shows it. `placeBy` says which point of the box (canvasX, canvasY) names — its top center, its right middle, its baseline — so a centered or right-aligned label is ONE call (needs a device). `anchor` does NOT do that: it never moves the text.

REPLY: a line "added … at seq N" and a line `id: <the new text's id>`; when a device laid the text out (any call with a style, tags, an anchor, wrap, a layer or `placeBy`), also `canvasBounds: [left, top, width, height]`, the box as drawn, and `canvasBaseline`, the point at the left end of its first line's baseline. `dryRun: true` MEASURES without adding: the same reply (box and baseline, `dryRun: true`, no seq), nothing written, no undo step — to size a label before you place anything (also inside a batch, where the box is known to the next op through `fromOp`). A plain call is written by the server alone, which cannot measure text: pass `placeBy` (e.g. {row: "top", column: "left"}, which is where it goes anyway) when you need the box. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes | Canvas-space x of the text box's top-left corner (or of the point `placeBy` names). |
| `canvasY` | number | yes | Canvas-space y of the text box's top-left corner (or of the point `placeBy` names). |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `anchor` | — | no | The point of the text box that stays put when the text grows or shrinks: {row: "top"\|"middle"\|"bottom", column: "left"\|"center"\|"right"}, or "automatic" (the default: the first line's baseline keeps its place). A picked anchor does not move the text; it aligns its paragraphs to the anchor's column (see anchorParagraphs). list_texts reports it. Needs a connected device. |
| `anchorParagraphs` | string — `all`, `reference`, `none` | no | Which paragraphs take a picked anchor's column: "all" (default), "reference" (only the first, or the last for the bottom row) or "none". A single paragraph always takes it. Only with a picked anchor. |
| `bold` | boolean | no | The shortcut for `weight`: true is 700, false is 400. |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Default: the document's automatic text colour. Light-canonical (the light-appearance value); see colorAppearance. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |
| `dryRun` | boolean | no | true: measure the text as this call would place it — the reply has its canvasBounds and canvasBaseline and dryRun: true — and write NOTHING. Needs a device. |
| `family` | string | no | A font family name from list_fonts, or `System` for the device's own system font. An unknown family fails with unknownFont. A NEW text or span without a family is in the app's own font, Inter (`Inter Variable`): the app bundles it, so the text is laid out the same on every device. The system font is not — a Mac sets it 4 to 5 % wider than an iPad or iPhone below 20 pt, with another line height. |
| `fontSize` | number | no | Point size, 1–512. A NEW text or span without one is 17 pt. |
| `inlineMath` | boolean | no | true: every $…$ in this text is shown as a typeset formula ($$…$$ for the large form, \$ for a dollar sign); false: $ is a normal character. SIZE: a formula is set so that its letters have the x-height of the text font around it — in Inter 1.235 times the font size up to 14 pt, falling to 1.167 times from 32 pt (1.22 at 17 pt, 1.20 at 24 pt: Inter's x-height follows its size; never under the font size, at most 1.5 times) — so give a formula NO size of its own to match its line. A span's `fontSize` on a `$…$` part is the size of the WORDS it is matched to: a 24 pt span is as large as a formula in 24 pt words, about 28.7 pt of mathematics. A text made by an app before 2.6 keeps its formulas at the font size. A `,` `.` `;` `:` `!` or `?` right after a formula that ends in a script is set a little off it (0.16 of the font size after a subscript, 0.08 after a superscript). |
| `italic` | boolean | no |  |
| `layer` | string — `front`, `back` | no | front (above the strokes; the default) or back (behind strokes and grids). Needs a connected device. |
| `pinned` | boolean | no | Excludes the text from selection transforms. Defaults to false. |
| `placeBy` | object | no | Which point of the box `canvasX` / `canvasY` name: {row: "top"\|"middle"\|"bottom"\| "baseline", column: "left"\|"center"\|"right"} — {row: "top", column: "center"} centers the box under the point, {row: "middle", column: "right"} ends it there. `baseline` is a point ON the first line's baseline (its left end, middle or right end). Default: the top-left corner. The box is the one the listing reports as `canvasBounds`. Needs a device with the `placeBy` capability. |
| `spans` | array | no | Style parts of the text independently instead of a single `text` string. Each span is {text, color?, fontSize?, bold?, italic?, family?}; any whole-field color/fontSize/bold/italic/ family above is the base a span's own value overrides. A `$…$` formula in a span is matched to the x-height of words of that span's size (see `inlineMath`). Supply `text` OR `spans`, not both. Requires a connected device. |
| `styleBase` | string — `factory` | no | Only `factory`, and it changes nothing: a text's defaults are fixed (Inter, 17 pt, the automatic color), never the user's current text style. Accepted so one set of arguments serves add_formula, add_arrow and add_text. |
| `tags` | array | no | Durable tags for this text, so find_elements can reach it later. |
| `text` | string | no | The text to place. Give `text` OR `spans`, exactly one of them. |
| `weight` | integer | no | How heavy the letters are: 100 Thin, 200 Extra Light, 300 Light, 400 Regular, 500 Medium, 600 Semibold, 700 Bold, 800 Extra Bold, 900 Black. For Inter, the app's own font (a text or span without a `family`), which has all nine; with another family it fails by name — use `bold` there. It wins over `bold`. Needs a device with the `textWeight` capability. |
| `wordWrap` | boolean | no | true: wrap lines at a fixed box width — `wrapWidth`, or the width the text has now; false: no wrapping, the box grows to the longest line (the default for a new text). Needs a connected device. |
| `wrapWidth` | number | no | Wrap at this box width (turns wordWrap on), in the text's own points before its transform — the space fontSize is in, so canvas points for an unscaled text. At least 24, rounded to a whole point. Needs a connected device. |

Each item of `spans`:

| Field | Type | Required | Description |
|---|---|---|---|
| `text` | string | yes | This span's text. |
| `bold` | boolean | no | The shortcut for `weight`: true is 700, false is 400. |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Default: the document's automatic text colour. Light-canonical (the light-appearance value); see colorAppearance. |
| `family` | string | no | A font family name from list_fonts, or `System` for the device's own system font. An unknown family fails with unknownFont. A NEW text or span without a family is in the app's own font, Inter (`Inter Variable`): the app bundles it, so the text is laid out the same on every device. The system font is not — a Mac sets it 4 to 5 % wider than an iPad or iPhone below 20 pt, with another line height. |
| `fontSize` | number | no | Point size, 1–512. A NEW text or span without one is 17 pt. |
| `italic` | boolean | no |  |
| `weight` | integer | no | How heavy the letters are: 100 Thin, 200 Extra Light, 300 Light, 400 Regular, 500 Medium, 600 Semibold, 700 Bold, 800 Extra Bold, 900 Black. For Inter, the app's own font (a text or span without a `family`), which has all nine; with another family it fails by name — use `bold` there. It wins over `bold`. Needs a device with the `textWeight` capability. |

### `edit_text`

Mutates an existing placed text by id: replace its string and/or move it, or restyle it with color/fontSize/bold/italic/family (whole-field) or a `spans` array (parts of it independently — a whole-field style is the base each span overrides). New characters given as `text` KEEP THE STYLE OF THE TEXT'S FIRST CHARACTER (font, size, color); a text of several styles becomes one run in that style, and style fields given beside `text` are set on top of it. `spans` say every run's style themselves. A STYLED edit (any of color/fontSize/bold/italic/family/spans present) restyles the EXISTING characters (or the new ones, if `text`/`spans` is given) and needs a connected device — plain edits do not. Position-only edits (canvasX and/or canvasY with no text/style) do not touch formatting. Colours: #RRGGBB(AA), light-canonical (see colorAppearance to author for the dark canvas). Font families come from list_fonts. `anchor` sets or clears ("automatic") the point of the box that stays put as the text grows (needs a device); an anchored text keeps that point when its characters change. `wordWrap` / `wrapWidth` turn word wrap on or off and set its width (needs a device). To move a text between layers use set_layer. `inlineMath` switches formulas on or off; omitted, the text keeps its setting. `canvasX` / `canvasY` say where the text is SHOWN — the top-left corner of its `canvasBounds`, or the point `placeBy` names — whatever transform it carries (a text the user dragged, turned or scaled in the app); either alone moves it along that axis. A turned or scaled text needs a device to be placed.

REPLY: a line "edited <id> at seq N"; when a device made the edit, also `canvasBounds: [left, top, width, height]`, the box as drawn after it. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `textId` | string | yes | The id of the text entry to edit. |
| `anchor` | — | no | The point of the text box that stays put when the text grows or shrinks: {row: "top"\|"middle"\|"bottom", column: "left"\|"center"\|"right"}, or "automatic" (the default: the first line's baseline keeps its place). A picked anchor does not move the text; it aligns its paragraphs to the anchor's column (see anchorParagraphs). list_texts reports it. Needs a connected device. |
| `anchorParagraphs` | string — `all`, `reference`, `none` | no | Which paragraphs take a picked anchor's column: "all" (default), "reference" (only the first, or the last for the bottom row) or "none". A single paragraph always takes it. Only with a picked anchor. |
| `bold` | boolean | no | The shortcut for `weight`: true is 700, false is 400. |
| `canvasX` | number | no | New canvas-space x of the text box's top-left corner as shown (or of the point `placeBy` names). |
| `canvasY` | number | no | New canvas-space y of the text box's top-left corner as shown (or of the point `placeBy` names). |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Default: the document's automatic text colour. Light-canonical (the light-appearance value); see colorAppearance. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |
| `family` | string | no | A font family name from list_fonts, or `System` for the device's own system font. An unknown family fails with unknownFont. A NEW text or span without a family is in the app's own font, Inter (`Inter Variable`): the app bundles it, so the text is laid out the same on every device. The system font is not — a Mac sets it 4 to 5 % wider than an iPad or iPhone below 20 pt, with another line height. |
| `fontSize` | number | no | Point size, 1–512. A NEW text or span without one is 17 pt. |
| `inlineMath` | boolean | no | true: every $…$ in this text is shown as a typeset formula ($$…$$ for the large form, \$ for a dollar sign); false: $ is a normal character. SIZE: a formula is set so that its letters have the x-height of the text font around it — in Inter 1.235 times the font size up to 14 pt, falling to 1.167 times from 32 pt (1.22 at 17 pt, 1.20 at 24 pt: Inter's x-height follows its size; never under the font size, at most 1.5 times) — so give a formula NO size of its own to match its line. A span's `fontSize` on a `$…$` part is the size of the WORDS it is matched to: a 24 pt span is as large as a formula in 24 pt words, about 28.7 pt of mathematics. A text made by an app before 2.6 keeps its formulas at the font size. A `,` `.` `;` `:` `!` or `?` right after a formula that ends in a script is set a little off it (0.16 of the font size after a subscript, 0.08 after a superscript). |
| `italic` | boolean | no |  |
| `placeBy` | object | no | Which point of the box `canvasX` / `canvasY` name: {row: "top"\|"middle"\|"bottom"\| "baseline", column: "left"\|"center"\|"right"} — {row: "top", column: "center"} centers the box under the point, {row: "middle", column: "right"} ends it there. `baseline` is a point ON the first line's baseline (its left end, middle or right end). Default: the top-left corner. The box is the one the listing reports as `canvasBounds`. Needs a device with the `placeBy` capability. |
| `spans` | array | no | Replace the text with independently-styled parts instead of a single `text` string. Same shape as add_text's `spans`. Requires a connected device. |
| `text` | string | no | Replacement text. Plain (no style/spans), this resets formatting to plain defaults — see the tool description. Styled (with color/fontSize/bold/italic/family/spans), it replaces the characters with the new style instead. |
| `weight` | integer | no | How heavy the letters are: 100 Thin, 200 Extra Light, 300 Light, 400 Regular, 500 Medium, 600 Semibold, 700 Bold, 800 Extra Bold, 900 Black. For Inter, the app's own font (a text or span without a `family`), which has all nine; with another family it fails by name — use `bold` there. It wins over `bold`. Needs a device with the `textWeight` capability. |
| `wordWrap` | boolean | no | true: wrap lines at a fixed box width — `wrapWidth`, or the width the text has now; false: no wrapping, the box grows to the longest line (the default for a new text). Needs a connected device. |
| `wrapWidth` | number | no | Wrap at this box width (turns wordWrap on), in the text's own points before its transform — the space fontSize is in, so canvas points for an unscaled text. At least 24, rounded to a whole point. Needs a connected device. |

Each item of `spans`:

| Field | Type | Required | Description |
|---|---|---|---|
| `text` | string | yes | This span's text. |
| `bold` | boolean | no | The shortcut for `weight`: true is 700, false is 400. |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Default: the document's automatic text colour. Light-canonical (the light-appearance value); see colorAppearance. |
| `family` | string | no | A font family name from list_fonts, or `System` for the device's own system font. An unknown family fails with unknownFont. A NEW text or span without a family is in the app's own font, Inter (`Inter Variable`): the app bundles it, so the text is laid out the same on every device. The system font is not — a Mac sets it 4 to 5 % wider than an iPad or iPhone below 20 pt, with another line height. |
| `fontSize` | number | no | Point size, 1–512. A NEW text or span without one is 17 pt. |
| `italic` | boolean | no |  |
| `weight` | integer | no | How heavy the letters are: 100 Thin, 200 Extra Light, 300 Light, 400 Regular, 500 Medium, 600 Semibold, 700 Bold, 800 Extra Bold, 900 Black. For Inter, the app's own font (a text or span without a `family`), which has all nine; with another family it fails by name — use `bold` there. It wins over `bold`. Needs a device with the `textWeight` capability. |

### `remove_text`

Removes a placed text entry from a document by id. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `textId` | string | yes | The id of the text entry to remove. |

### `list_texts`

Lists a document's placed texts, one per text — authored by a connected InfinitySketch device. REQUIRES a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. Returns the device's listing verbatim as text; this call never writes to the document. unknownDoc if the document doesn't exist.

REPLY: an ARRAY of `{id, text, canvasBounds, canvasBaseline, pinned, opacity, tags, anchor, layer, color, fontSize, family, bold, italic, weight?, spans, alignment, wordWrap, wrapWidth, inlineMath}`. The box is `canvasBounds` ([x, y, w, h], canvas space), NOT `bounds`; `canvasBaseline` is the point at the left end of the first line's baseline (what placeBy's `baseline` row names). `tags` is always there, [] for none. NARROW it with `ids`, `tags` (+ `match`) and `fields` (e.g. ["id", "canvasBounds", "canvasBaseline"]) — the same on every list_* tool. `anchor` is the text's picked anchor — the point of its box that stays put as the text grows — as {row: top|middle|bottom, column: left|center|right}; ABSENT means automatic (the first line's baseline keeps its place). `layer` is `front` (in front of the strokes) or `back` (behind strokes and grids); a document from before object layers has no such key and lists every text as `front`. The STYLE is add_text's own vocabulary, so it can be sent back: a text in one style has top-level `color`, `fontSize`, `family`, `bold`, `italic`; a text whose parts differ has `spans` instead ({text, color, fontSize, family, bold, italic, weight?} each) and no top-level style. `weight` (100–900) is there only for a weight that is neither Regular nor Bold — those two are what `bold` says. `color` is light-canonical and ABSENT for the automatic color; `family` is `System` for the device's system font (an app without its own font leaves it out). `alignment` is left / center / right / justified / natural, or mixed. `wordWrap` is true when the text wraps at a fixed width, then `wrapWidth` gives it (the text's own points, before its transform). `inlineMath` is true when every $…$ in the text shows as a typeset formula (add_text / edit_text set it).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to list placed texts from. |
| `fields` | array | no | Only these fields of each entry, e.g. ["id", "text", "canvasBounds"]; `id` is always kept. Omitted: every field. |
| `ids` | array | no | Only these elements (their ids). Omitted: every element. |
| `match` | string — `any`, `all` | no | With `tags`: `any` (default) — at least one of them; `all` — every one. |
| `tags` | array | no | Only elements carrying these tags (see `match`). With `ids` as well, an element must satisfy both. |

### `list_fonts`

The font families installed on the connected device, sorted. Call this before setting a `family` on add_text/edit_text — an unknown family is rejected with unknownFont, which names the nearest family the device has (`Inter` is refused with `Inter Variable`). `Inter Variable` is the font the app bundles and the default of a new text. A named family is laid out the same on a Mac, an iPad and an iPhone; the device's own system font (`family: "System"`, not in this list) is not. REQUIRES a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. Read-only: it never writes to the document, so there is no seq assigned and nothing to retry.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name): every request to a device is addressed through one. The answer is the device's and the same for any document. |

---

## Images — reference

### `add_image`

Place an image into a document. `path` names an image FILE ON THE MACHINE THIS SERVER RUNS ON — it must be absolute (a leading ~ is expanded), and the server reads it itself, so no image data passes through your context. Write a generated image to a file and pass its path; do not try to inline it. (canvasX, canvasY) is the placement's TOP-LEFT corner. Optional canvasWidth/canvasHeight (canvas points) resize it — OMIT BOTH FOR THE IMAGE'S NATURAL PIXEL SIZE, which for a photo is thousands of points across; give one to preserve aspect ratio, both for exact. Optional `opacity` (0..1, default 1). Requires a connected device (the image is decoded there) — noDeviceAvailable otherwise. The reply names the new image's id, the canvasBounds it actually occupies, and the source's pixel size, so you can size it correctly in one follow-up rather than by rendering and guessing. Errors name the file: imagePathNotAbsolute, imageFileNotFound, imageFileUnreadable, imageFileEmpty, imageTooLarge, imageCorrupt (a truncated or damaged PNG/JPEG/GIF — this is checked because no image DECODER catches it: a truncated PNG decodes to the right size and renders blank). unknownDoc if the document doesn't exist.

| Argument | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes | Canvas-space x of the placement's top-left corner. |
| `canvasY` | number | yes | Canvas-space y of the placement's top-left corner. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `path` | string | yes | Absolute path to a PNG/JPEG/GIF (or anything else the device can decode) on the server's own filesystem. A leading ~ is expanded; a relative path is refused rather than resolved against a working directory you cannot see. |
| `canvasHeight` | number | no | Canvas-point height. Omit both for the image's natural pixel size; give one to preserve aspect ratio. |
| `canvasWidth` | number | no | Canvas-point width. Omit both for the image's natural pixel size; give one to preserve aspect ratio. |
| `layer` | string — `front`, `back` | no | back (behind strokes and grids; the default for images) or front (above the strokes). Move it later with set_layer. |
| `opacity` | number | no | 0..1. Defaults to 1. |
| `tags` | array | no | Durable tags for this image, so find_elements can reach it later. |

### `list_images`

Lists a document's placed images, one per image, as {id, bounds:[x,y,w,h] (canvas space), pinned, opacity} — authored by a connected InfinitySketch device. REQUIRES a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. Returns the device's listing verbatim as text; this call never writes to the document. unknownDoc if the document doesn't exist.

REPLY: an ARRAY of `{id, canvasBounds, pinned, opacity, tags, layer}`. The box is `canvasBounds`, NOT `bounds`. `layer` is `front` or `back` — where the image paints when unpinned; a pinned image paints under everything but the paper. An empty array means the document has no images.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to list placed images from. |
| `fields` | array | no | Only these fields of each entry, e.g. ["id", "text", "canvasBounds"]; `id` is always kept. Omitted: every field. |
| `ids` | array | no | Only these elements (their ids). Omitted: every element. |
| `match` | string — `any`, `all` | no | With `tags`: `any` (default) — at least one of them; `all` — every one. |
| `tags` | array | no | Only elements carrying these tags (see `match`). With `ids` as well, an element must satisfy both. |

### `remove_image`

Remove a placed image from a document by its id (as returned by add_image or reported by get_selection). unknownDoc if the document doesn't exist; imageNotFound if no placed image has that id. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `imageId` | string | yes | The id of the placed image to remove. |

---

## Arrows — reference

### `list_arrows`

Lists a document's arrows, one per arrow — authored by a connected InfinitySketch device with the `arrows` capability (noDeviceAvailable if none). Never writes.

REPLY: an ARRAY of `{id, canvasPoints, nodes, canvasBounds, startHead, endHead, startAnchor, endAnchor, drawnWidth, unscaledWidth, keepsWidth, headLength, headAngle, endHeadLength, endHeadAngle, headsLinked, dashPattern, dashAlignment, dashCorners, dashAnchor, dashEndsOn, dashOffset, cornerJoin, cornerMiterLimit?, color, opacity, fillColor?, fillOpacity?, pinned, layer, tags, closed, filled}`. `closed` true: the path runs on from its last node to its first — a rectangle, a circle, a dot (add_shape makes them) — so it has NO ends: the two heads and anchors are kept but not drawn, and every node, the first too, is a point the line turns at. `filled` true: the inside is painted — in `fillColor` (light-canonical, with `fillOpacity`) when the shape has a fill color of its own, else in the line's color; the two keys are absent then. `cornerJoin` (round / miter / bevel) is how the corners turn while they share one — else the join a new corner gets — and each corner's own is `nodes[].join` (with `miterLimit` for a miter). `dashAlignment` (fitGaps / fitPattern / exact) with `dashCorners`, `dashAnchor`, `dashEndsOn` and `dashOffset` (widths) says how the dash pattern is laid along the shaft. `keepsWidth` true: a scale moves the points and keeps `drawnWidth`; false: a scale changes `drawnWidth` too, and `unscaledWidth` is the width before it (restore_stroke_widths goes back to it; equal to `drawnWidth` otherwise). `headLength` (widths) and `headAngle` (degrees) shape the start head — and both while `headsLinked` — and `endHeadLength` / `endHeadAngle` are the end head's as drawn; `dashPattern` is the shaft's dash / gap list in widths, [] = solid. `canvasPoints` are the arrow's NODE positions in canvas space, start first (an arrow has no transform: moving one rewrites its nodes). `nodes` gives each node as `{canvasX, canvasY, type, join?, miterLimit?, roundness?}`: type `corner` (a sharp point), `smooth` (the curve passes through it smoothly, its tangent computed from its neighbours; `roundness` scales that tangent, 0–2, reported only when not 1; an Edit arc writes these). `canvasBounds` is the box of the CENTER LINE (the curve through the nodes, without the line's width and the heads); the replies of add_arrow and add_shape and render_sketch's metadata give the box of the INK, which is wider by the width and the heads — a read-back check compares like with like. Head angles are listed with three decimals (the default head is 32.005). `drawnWidth` is the line's width in canvas points — what it draws. `color` is light-canonical `#RRGGBBAA` (its alpha is `opacity`). `layer` is `front` or `back`.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to list arrows from. |
| `fields` | array | no | Only these fields of each entry, e.g. ["id", "text", "canvasBounds"]; `id` is always kept. Omitted: every field. |
| `ids` | array | no | Only these elements (their ids). Omitted: every element. |
| `match` | string — `any`, `all` | no | With `tags`: `any` (default) — at least one of them; `all` — every one. |
| `tags` | array | no | Only elements carrying these tags (see `match`). With `ids` as well, an element must satisfy both. |

### `list_arrow_presets`

Lists the user's arrow style presets — app-wide on the connected device, in the order the user keeps them (built-ins: Line, Dashed line, Arrow, Double arrow, Open chevron, Dimension, each possibly renamed, edited or deleted). Pass a name as `preset` to add_arrow or restyle_arrows. A PRESET HOLDS NO COLOR: it is the shape (ends, width, heads, line type, corners, layer), and what it is applied to keeps its color and opacity. Needs a device with the `arrows` capability; `docId` only routes the request. Never writes.

Manage them with save_arrow_preset, rename_arrow_preset, delete_arrow_preset, move_arrow_preset and restore_arrow_presets (capability `arrowPresetWrites`).

REPLY: an ARRAY of `{id, index, name, startHead, endHead, startAnchor, endAnchor, drawnWidth, headLength, headAngle, endHeadLength, endHeadAngle, headsLinked, dashPattern, dashAlignment, dashCorners, dashAnchor, dashEndsOn, dashOffset, layer, keepsWidth, duplicateName}` — the same fields and units list_arrows reports, without `color` and `opacity`. Names may repeat: `duplicateName` is true for every preset sharing its name (any letter case), and `preset` then takes the FIRST of them.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask. |

### `add_arrow`

Places an arrow — the same object the app's Arrow tool draws: a line through `canvasPoints` (corners; two points = straight) or through `nodes` (corner and smooth points — list_arrows' shape; a smooth point's curve is derived, there are no handles) with a shape at each end, on top of Front objects (or `layer: "back"`). Give exactly one of `canvasPoints` and `nodes`. Every style field you omit takes the USER'S NEW-ARROW STYLE (what their Arrow tool draws now: tips, placements, width, color, head, line type, layer) — or, with `preset`, that preset's style; the fields you pass override either. `styleBase: "factory"` takes the omitted fields from the app's built-in style instead (round start, filled head, the middle width, black — white on dark paper —, solid, front): pass it from a script, so the same script draws the same arrow whatever the user has set. `color` is light-canonical (`colorAppearance: "dark"` for a dark-authored hex). REQUIRES a device with the `arrows` capability. `keepsWidth` (default true, as for the user's own arrows) decides whether a later scale changes the arrow's width. `closed: true` (three points or more) joins the last point to the first with a real corner there — an outline with no seam and no heads — and `filled: true` beside it paints the inside in the line's color: a face that stacks with the other objects, which a fill_region (strokes, always below every object) cannot. For a rectangle, an ellipse, a circle or a dot use add_shape. REPLY: the seq, `arrowId` and `canvasBounds: [left, top, width, height]` — the INK's box, with the line's width and the heads (absent from an app before 2.6). Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `canvasPoints` | array | no | [[x, y], …] — at least two points and at most 4000, start first, in canvas points; each is a sharp corner. Or give `nodes`. A denser line (a plotted curve) has to be thinned first — keep its turning points, or a few smooth `nodes` carry it. |
| `closed` | boolean | no | true: a CLOSED path — the line runs on from the last point to the first and turns there like at every corner, so there is no seam, no ends and no heads. Needs three points. false: open it again (its heads return). Omitted: an open path for add_arrow, unchanged for reshape_arrow. |
| `color` | string | no | #RRGGBB or #RRGGBBAA, light-canonical (see colorAppearance); the alpha is the opacity. |
| `colorAppearance` | string — `light`, `dark` | no | "dark" when `color` was chosen for a dark page. Default light. |
| `cornerJoin` | string — `round`, `miter`, `bevel` | no | How EVERY interior corner point turns: round (default), miter (sharp, cut to a bevel past cornerMiterLimit) or bevel. Per point in `nodes[].join`. |
| `cornerMiterLimit` | number | no | A sharp (miter) corner's limit in half line widths (1–20; default 10); alone it makes the corners sharp. |
| `cornerRadius` | number | no | Draw every corner point between two straight pieces rounded with this radius, in canvas points (0 = sharp, the default). The points stay the sharp corners; the fillets are quarter circles, smaller where a piece is too short. Stored on the arrow (list_arrows' `cornerRadius`); reshape_arrow takes it alone too. |
| `dashAlignment` | string — `fitGaps`, `fitPattern`, `exact` | no | How a dashed shaft's pattern is laid: fitGaps (default — dashes exact, gaps adjusted, ends as dashEndsOn), fitPattern (dashes and gaps scaled together; dots stay dots), exact (unchanged from dashAnchor, cut where it lands). With the fit modes `dashCorners` (default true) fits each run between corners on its own. Ignored for a solid line. |
| `dashAnchor` | string — `start`, `end`, `center` | no | Where an `exact` pattern starts: start (default), end, or center (both ends cut alike). |
| `dashCorners` | boolean | no | Fit modes only (default true): each run between corner points fitted on its own with the chosen fit, a dash centered on every corner; the arrow's two ends still follow dashEndsOn. No effect with exact. |
| `dashEndsOn` | string — `dash`, `gap`, `halfDash` | no | What both ends of a fitGaps / fitPattern shaft finish on: dash (default), gap, halfDash. |
| `dashOffset` | number | no | Shifts the pattern, in arrow widths (−50…50; default 0): a positive value starts the shaft that far into the pattern (SVG's dash offset); in the fit modes, within the fitted pattern. |
| `dashPattern` | array | no | The shaft's line type: dash, gap, dash, gap … in arrow widths (at most 8 numbers, each 0–50); a dash of 0 is a round dot. [] is solid (default); [3, 2] dashed, [0, 2] dotted, [4, 2, 0, 2] dash-dot. Heads stay solid; the gaps adjust so both ends finish on a dash. |
| `drawnWidth` | number | no | Line width in canvas points (0.5–40). |
| `endAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the end's ink sits: endsAtPoint (stops on the point; default for a new arrow) or centeredOnPoint (half a width past it, like a stroke's cap). |
| `endHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the end — the head. |
| `endHeadAngle` | number | no | The END head's own tip half-angle in degrees (15–60). Giving it unlinks the heads. |
| `endHeadLength` | number | no | The END head's own length in widths (2–10). Giving it unlinks the heads; omitted, the end head follows headLength. |
| `endInset` | number | no | Pull the end back along the line by this many canvas points (0–10000): the end point moves to the point of the drawn line that far from it, so a line drawn between two centres stops short of a dot or a cross there. It must stay inside the end's own piece of the line. Not for a closed path. |
| `fillColor` | string | no | A FILLED shape's own fill color: #RRGGBB or #RRGGBBAA (the alpha is the fill's opacity), light-canonical like `color` (`colorAppearance` applies to it too) — so a white box with a black border is ONE object. "line": no color of its own, the inside is the line's color again. Omitted on an add: with `color` given the inside is that color too; with neither, the shape takes the user's new-arrow style whole — normally the line's color, and when that style has a fill color the reply names it (`fillColor`). Omitted on a restyle: unchanged. Only a filled shape shows it; given for anything else it is refused. Needs a device with the `fillColor` capability. |
| `fillOpacity` | number | no | 0…1 — how opaque a filled shape's INSIDE is, apart from its line (overrides the alpha of `fillColor`). Without a fill color of its own the inside takes the line's color first, so `color` with `fillOpacity: 0.2` is a faint face in the line's color under a solid border. |
| `filled` | boolean | no | true: the area a closed path encloses is painted too — in the line's color and together with the line (a translucent shape is even), or in `fillColor` when that is given. Needs a closed path; opening a filled path takes `filled: false` beside `closed: false`. |
| `headAngle` | number | no | Half the angle at each head's tip, in degrees (15–60, default 32): the start head's, and both heads' while they are linked. |
| `headLength` | number | no | Head length in arrow widths, tip to base (2–10, default 4): the start head's, and both heads' while they are linked (the default). |
| `headsLinked` | boolean | no | true: one length and angle for both heads (relinking gives the end head the start head's values); false: the end head keeps its own. |
| `keepsWidth` | boolean | no | Keep width when scaling: true (the default for new arrows and the built-in presets) keeps the arrow's drawnWidth — and so its heads and dashes, which are in widths — when it is scaled (transform_elements, a live selection's scale); false scales the width with the arrow, and restore_stroke_widths can take that back (list_arrows' `unscaledWidth`). |
| `layer` | string — `front`, `back` | no | front (above the strokes) or back (behind strokes and grids). Default: the layer the user's own new arrows go to (the Arrow tool's Layer setting, normally front). |
| `nodes` | array | no | At least two nodes and at most 4000, start first: {canvasX, canvasY, type?, join?, miterLimit?, roundness?}. type corner (default; a sharp point), smooth (the curve passes through smoothly — centripetal Catmull-Rom from the neighbours; roundness 0–2 scales its tangent, 1 the default). Instead of canvasPoints. |
| `opacity` | number | no | 0…1 — the color's alpha (overrides the alpha of `color`). |
| `preset` | string | no | A preset name from list_arrow_presets (any letter case): its shape is applied first (a preset holds no color — the arrow has the new-arrow color unless `color` is given), the other fields override it. An unknown name fails with unknownPreset and lists the names there are. |
| `startAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the start's ink sits: endsAtPoint (stops on the point; default for a new arrow) or centeredOnPoint (half a width past it, like a stroke's cap). |
| `startHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the start. |
| `startInset` | number | no | Pull the start back along the line by this many canvas points (0–10000): the start point moves to the point of the drawn line that far from it, so a line drawn between two centres stops short of a dot or a cross there. It must stay inside the start's own piece of the line. Not for a closed path. |
| `styleBase` | string — `user`, `factory` | no | Where every style field you leave out comes from. user (default): the user's own current style — right when you draw beside the user. factory: the app's built-in style, the same on every device whatever the user has set — right for a script, which otherwise draws differently after the user changed their tool. Needs a device with the `styleBase` capability. |
| `tags` | array | no | Durable tags for the new arrow (see tag_elements); find it again later with find_elements. |

Each item of `nodes`:

| Field | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes |  |
| `canvasY` | number | yes |  |
| `join` | string — `round`, `miter`, `bevel` | no | An interior corner's join (default: the arrow's cornerJoin). Not for an end or a smooth node. |
| `miterLimit` | number | no | A miter corner's limit in half widths (1–20). |
| `roundness` | number | no | A smooth node's roundness: how wide the bend runs through it, as a factor on its tangent — 1 the usual curve (default), 0 nearly a corner, 2 the widest. Not for a corner. |
| `type` | string — `corner`, `smooth` | no | corner (default) or smooth. |

### `add_shape`

Places a closed shape as ONE object: a `rectangle` (`canvasRect`, and `cornerRadius` for rounded corners, stored on the shape) or an `ellipse` (`canvasRect`), a `circle` (`canvasX`, `canvasY`, `radius`), a `polygon` (`canvasPoints`) or a solid `dot` (`canvasX`, `canvasY`, `diameter`). It is an ARROW object with a closed path — list_arrows shows it (`closed: true`), restyle_arrows, reshape_arrow, transform_elements, set_layer, tag_elements and remove_arrow work on it, and it stacks with the other objects (a later one lies on top; reorder_elements). That is the difference to fill_region and draw_dots, which make STROKES: those always lie below every arrow, text and formula. The geometry is the LINE'S CENTER: a rectangle of `canvasRect` drawn 2 wide reaches 1 past it on every side. `filled: true` paints the inside too, in the line's color, once (a translucent shape is even) — or in `fillColor`, the inside's own color (with `fillOpacity`): a white box with a black border is one call. For a face without a visible border give the line the face's color. A `dot` is always solid and exactly `diameter` across, ink to ink — its line is `drawnWidth`, but at most half the diameter. A closed path has no ends: there are no heads. Every style field you omit takes the user's new-arrow style, or the app's own with `styleBase: "factory"` — pass that from a script. `color` is light-canonical (`colorAppearance: "dark"` for a dark-authored hex). REQUIRES a device with the `arrows` and `closedPaths` capabilities (an app from before closed paths is told to update). Many shapes in one edit: `batch`. REPLY: the seq, `arrowId`, `canvasBounds: [left, top, width, height]` — the ink's box — and `drawnWidth`. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `shape` | string — `rectangle`, `ellipse`, `circle`, `polygon`, `dot` | yes | What to place. Each shape takes its own geometry arguments and refuses the others by name. |
| `canvasPoints` | array | no | polygon: [[x, y], …] — at least three corners in canvas points. The path closes from the last to the first; do not repeat the first. |
| `canvasRect` | array | no | rectangle / ellipse: [x, y, width, height] of the line's center, in canvas points; width and height above 0. An ellipse is the one inscribed in it. |
| `canvasX` | number | no | circle / dot: the center's x, in canvas points. |
| `canvasY` | number | no | circle / dot: the center's y, in canvas points. |
| `color` | string | no | #RRGGBB or #RRGGBBAA, light-canonical (see colorAppearance); the alpha is the opacity. The line's color, and the fill's unless `fillColor` is given. |
| `colorAppearance` | string — `light`, `dark` | no | "dark" when `color` was chosen for a dark page. Default light. |
| `cornerJoin` | string — `round`, `miter`, `bevel` | no | How every corner of a rectangle or polygon turns: round (default), miter (sharp) or bevel. |
| `cornerMiterLimit` | number | no | A sharp (miter) corner's limit in half line widths (1–20; default 10); alone it makes the corners sharp. |
| `cornerRadius` | number | no | rectangle: round each corner by this radius, in canvas points (a radius past half the shorter side draws as that); 0 or omitted, sharp corners. Stored on the shape: its four points stay the corners, the user can change the radius in Properties, and list_arrows reports it. |
| `dashAlignment` | string — `fitGaps`, `fitPattern`, `exact` | no | How a dashed line's pattern is laid: fitGaps (default), fitPattern or exact — as add_arrow's. |
| `dashAnchor` | string — `start`, `end`, `center` | no | Where an `exact` pattern starts. |
| `dashCorners` | boolean | no | Fit modes only (default true): each side between two corners fitted on its own, a dash centered on every corner. |
| `dashOffset` | number | no | Shifts the pattern, in line widths (−50…50; default 0). |
| `dashPattern` | array | no | The line type: dash, gap, dash, gap … in line widths (at most 8 numbers, each 0–50); a dash of 0 is a round dot. [] is solid. Round a closed path the pattern closes on itself: a whole number of periods, and with dashCorners a dash centered on every corner. Not for a dot. |
| `diameter` | number | no | dot: how wide the solid dot is, ink to ink, in canvas points (1–2000). |
| `drawnWidth` | number | no | Line width in canvas points (0.5–40). For a dot: at most half its diameter is used. |
| `fillColor` | string | no | A FILLED shape's own fill color: #RRGGBB or #RRGGBBAA (the alpha is the fill's opacity), light-canonical like `color` (`colorAppearance` applies to it too) — so a white box with a black border is ONE object. "line": no color of its own, the inside is the line's color again. Omitted on an add: with `color` given the inside is that color too; with neither, the shape takes the user's new-arrow style whole — normally the line's color, and when that style has a fill color the reply names it (`fillColor`). Omitted on a restyle: unchanged. Only a filled shape shows it; given for anything else it is refused. Needs a device with the `fillColor` capability. |
| `fillOpacity` | number | no | 0…1 — how opaque a filled shape's INSIDE is, apart from its line (overrides the alpha of `fillColor`). Without a fill color of its own the inside takes the line's color first, so `color` with `fillOpacity: 0.2` is a faint face in the line's color under a solid border. |
| `filled` | boolean | no | Paint the inside too — in the line's color, or in `fillColor` (default false). A dot is always filled. |
| `keepsWidth` | boolean | no | true (default): a later scale moves the shape's points and keeps its line width; false: the width scales too. |
| `layer` | string — `front`, `back` | no | front (above the strokes) or back (behind strokes and grids). Default: the layer the user's own new arrows go to. |
| `opacity` | number | no | 0…1 — the color's alpha (overrides the alpha of `color`). |
| `preset` | string | no | A preset name from list_arrow_presets: its line width, line type and corners are applied first, the other fields override it. |
| `radius` | number | no | circle: the radius of the line's center, in canvas points, above 0. The ink reaches half a drawnWidth past it. |
| `styleBase` | string — `user`, `factory` | no | Where every style field you leave out comes from. user (default): the user's own current style — right when you draw beside the user. factory: the app's built-in style, the same on every device whatever the user has set — right for a script, which otherwise draws differently after the user changed their tool. Needs a device with the `styleBase` capability. |
| `tags` | array | no | Durable tags for the new shape (see tag_elements); find it again later with find_elements. |

### `reshape_arrow`

Replaces one arrow's geometry — its `canvasPoints` (corners) or `nodes` (list_arrows' shape: corner / smooth) — keeping its id, style, layer, tags and place in the stacking order. Read the current nodes with list_arrows, change what you need, send them back. A pinned arrow is reshaped too, as transform_elements moves one (pinning protects it from the user's touches). `closed` / `filled` close or open the path and fill it or not; with one of them the geometry may be left out, and the points stay. REQUIRES a device with the `arrows` capability. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `arrowId` | string | yes | The arrow (list_arrows' `id`). |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `canvasPoints` | array | no | [[x, y], …] — at least two points and at most 4000, start first, in canvas points; each a sharp corner. Or give `nodes`. |
| `closed` | boolean | no | true: a CLOSED path — the line runs on from the last point to the first and turns there like at every corner, so there is no seam, no ends and no heads. Needs three points. false: open it again (its heads return). Omitted: an open path for add_arrow, unchanged for reshape_arrow. |
| `cornerRadius` | number | no | Draw every corner point between two straight pieces rounded with this radius, in canvas points (0 = sharp, the default). The points stay the sharp corners; the fillets are quarter circles, smaller where a piece is too short. Stored on the arrow (list_arrows' `cornerRadius`); reshape_arrow takes it alone too. |
| `endInset` | number | no | Pull the end back along the line by this many canvas points (0–10000): the end point moves to the point of the drawn line that far from it, so a line drawn between two centres stops short of a dot or a cross there. It must stay inside the end's own piece of the line. Not for a closed path. |
| `filled` | boolean | no | true: the area a closed path encloses is painted too — in the line's color and together with the line (a translucent shape is even), or in `fillColor` when that is given. Needs a closed path; opening a filled path takes `filled: false` beside `closed: false`. |
| `nodes` | array | no | At least two nodes and at most 4000, start first: {canvasX, canvasY, type?, join?, miterLimit?, roundness?}. type corner (default; a sharp point), smooth (the curve passes through smoothly — centripetal Catmull-Rom from the neighbours; roundness 0–2 scales its tangent, 1 the default). Instead of canvasPoints. |
| `startInset` | number | no | Pull the start back along the line by this many canvas points (0–10000): the start point moves to the point of the drawn line that far from it, so a line drawn between two centres stops short of a dot or a cross there. It must stay inside the start's own piece of the line. Not for a closed path. |

Each item of `nodes`:

| Field | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes |  |
| `canvasY` | number | yes |  |
| `join` | string — `round`, `miter`, `bevel` | no | An interior corner's join (default: the arrow's cornerJoin). Not for an end or a smooth node. |
| `miterLimit` | number | no | A miter corner's limit in half widths (1–20). |
| `roundness` | number | no | A smooth node's roundness: how wide the bend runs through it, as a factor on its tangent — 1 the usual curve (default), 0 nearly a corner, 2 the widest. Not for a corner. |
| `type` | string — `corner`, `smooth` | no | corner (default) or smooth. |

### `restyle_arrows`

Changes the style of named arrows — a `preset`, and/or any of `startHead`, `endHead`, `startAnchor`, `endAnchor`, `drawnWidth`, `headLength`, `headAngle`, `endHeadLength`, `endHeadAngle`, `headsLinked`, `dashPattern`, `dashAlignment`, `dashCorners`, `dashAnchor`, `dashEndsOn`, `dashOffset`, `color` (light-canonical, or `colorAppearance: "dark"`; its alpha sets the opacity too), `opacity`, `keepsWidth`, and for FILLED shapes `fillColor` / `fillOpacity` (the inside's own color; `fillColor: "line"` takes it away; refused when a named arrow is not filled); what you omit stays. Turning `keepsWidth` on leaves the current width as it is (restore_stroke_widths takes an earlier scale back). ATOMIC: every id must resolve or nothing changes. Their points never change (move them with transform_elements' `arrowIds`). REQUIRES a device with the `arrows` capability. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | Arrow ids, from list_arrows. |
| `color` | string | no | #RRGGBB or #RRGGBBAA, light-canonical (see colorAppearance). |
| `colorAppearance` | string — `light`, `dark` | no | "dark" when `color` was chosen for a dark page. Default light. |
| `cornerJoin` | string — `round`, `miter`, `bevel` | no | How EVERY interior corner point turns: round (default), miter (sharp, cut to a bevel past cornerMiterLimit) or bevel. Per point in `nodes[].join`. |
| `cornerMiterLimit` | number | no | A sharp (miter) corner's limit in half line widths (1–20; default 10); alone it makes the corners sharp. |
| `dashAlignment` | string — `fitGaps`, `fitPattern`, `exact` | no | How a dashed shaft's pattern is laid: fitGaps (default — dashes exact, gaps adjusted, ends as dashEndsOn), fitPattern (dashes and gaps scaled together; dots stay dots), exact (unchanged from dashAnchor, cut where it lands). With the fit modes `dashCorners` (default true) fits each run between corners on its own. Ignored for a solid line. |
| `dashAnchor` | string — `start`, `end`, `center` | no | Where an `exact` pattern starts: start (default), end, or center (both ends cut alike). |
| `dashCorners` | boolean | no | Fit modes only (default true): each run between corner points fitted on its own with the chosen fit, a dash centered on every corner; the arrow's two ends still follow dashEndsOn. No effect with exact. |
| `dashEndsOn` | string — `dash`, `gap`, `halfDash` | no | What both ends of a fitGaps / fitPattern shaft finish on: dash (default), gap, halfDash. |
| `dashOffset` | number | no | Shifts the pattern, in arrow widths (−50…50; default 0): a positive value starts the shaft that far into the pattern (SVG's dash offset); in the fit modes, within the fitted pattern. |
| `dashPattern` | array | no | The shaft's line type: dash, gap, dash, gap … in arrow widths (at most 8 numbers, each 0–50); a dash of 0 is a round dot. [] is solid (default); [3, 2] dashed, [0, 2] dotted, [4, 2, 0, 2] dash-dot. Heads stay solid; the gaps adjust so both ends finish on a dash. |
| `drawnWidth` | number | no | Line width in canvas points (0.5–40). |
| `endAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the end's ink sits: endsAtPoint (stops on the point; default for a new arrow) or centeredOnPoint (half a width past it, like a stroke's cap). |
| `endHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the end — the head. |
| `endHeadAngle` | number | no | The END head's own tip half-angle in degrees (15–60). Giving it unlinks the heads. |
| `endHeadLength` | number | no | The END head's own length in widths (2–10). Giving it unlinks the heads; omitted, the end head follows headLength. |
| `fillColor` | string | no | A FILLED shape's own fill color: #RRGGBB or #RRGGBBAA (the alpha is the fill's opacity), light-canonical like `color` (`colorAppearance` applies to it too) — so a white box with a black border is ONE object. "line": no color of its own, the inside is the line's color again. Omitted on an add: with `color` given the inside is that color too; with neither, the shape takes the user's new-arrow style whole — normally the line's color, and when that style has a fill color the reply names it (`fillColor`). Omitted on a restyle: unchanged. Only a filled shape shows it; given for anything else it is refused. Needs a device with the `fillColor` capability. |
| `fillOpacity` | number | no | 0…1 — how opaque a filled shape's INSIDE is, apart from its line (overrides the alpha of `fillColor`). Without a fill color of its own the inside takes the line's color first, so `color` with `fillOpacity: 0.2` is a faint face in the line's color under a solid border. |
| `headAngle` | number | no | Half the angle at each head's tip, in degrees (15–60, default 32): the start head's, and both heads' while they are linked. |
| `headLength` | number | no | Head length in arrow widths, tip to base (2–10, default 4): the start head's, and both heads' while they are linked (the default). |
| `headsLinked` | boolean | no | true: one length and angle for both heads (relinking gives the end head the start head's values); false: the end head keeps its own. |
| `keepsWidth` | boolean | no | Keep width when scaling: true (the default for new arrows and the built-in presets) keeps the arrow's drawnWidth — and so its heads and dashes, which are in widths — when it is scaled (transform_elements, a live selection's scale); false scales the width with the arrow, and restore_stroke_widths can take that back (list_arrows' `unscaledWidth`). |
| `opacity` | number | no | 0…1. |
| `preset` | string | no | A preset name from list_arrow_presets (any letter case): its shape is applied first — each arrow keeps its own layer and its own color and opacity (a preset holds none) — and the other fields override it. |
| `startAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the start's ink sits: endsAtPoint (stops on the point; default for a new arrow) or centeredOnPoint (half a width past it, like a stroke's cap). |
| `startHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the start. |

### `remove_arrow`

Removes an arrow from a document by id (from list_arrows). Done by the SERVER, so it needs no connected device and works on a document nobody has open. arrowNotFound when no arrow has that id. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `arrowId` | string | yes | The id of the arrow to remove, from list_arrows. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |

### `save_arrow_preset`

Saves an arrow style preset. NEW by default — from an arrow (`arrowId` in `docId`), from the user's new-arrow style (`fromNewArrowStyle: true`, also the default source), with any style fields overriding the source; `name` names it ("Preset N" when absent). With `replace: true` it OVERWRITES the style of the preset `id` or `name` names, keeping its place (and its name — unless both `id` and a new `name` are given). Every ArrowStyle field can be given, but a preset holds NO COLOR: `color` (light-canonical), `opacity`, `fillColor` and `fillOpacity` are accepted but not saved, whatever the source. These are the user's DEVICE settings (app-wide on the connected device, not part of any document): no document is written and there is no undo step, and the user sees the change at once in every open Presets row. Needs a device with the `arrowPresetWrites` capability; `docId` only routes. REPLY: `{changed: {id, index, name}?, presets: [...]}` — `presets` is the resulting list exactly as list_arrow_presets reports it (`id`, `index`, `name`, `duplicateName` and every style field).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask (and holds `arrowId`). |
| `arrowId` | string | no | Take the style of this arrow (list_arrows) in docId. |
| `color` | string | no | #RRGGBB or #RRGGBBAA, light-canonical (see colorAppearance). |
| `colorAppearance` | string — `light`, `dark` | no | "dark" when `color` was chosen for a dark page. |
| `cornerJoin` | string — `round`, `miter`, `bevel` | no | How corners turn: round (default), miter (sharp) or bevel. |
| `cornerMiterLimit` | number | no | A sharp corner's limit in half widths (1–20). |
| `dashAlignment` | string — `fitGaps`, `fitPattern`, `exact` | no | How the dash pattern is laid along the shaft (see add_arrow). |
| `dashAnchor` | string — `start`, `end`, `center` | no | Where an exact pattern starts. |
| `dashCorners` | boolean | no | The fit modes' Corners switch (see add_arrow). |
| `dashEndsOn` | string — `dash`, `gap`, `halfDash` | no | What a fitted shaft's ends finish on. |
| `dashOffset` | number | no | The pattern's offset in widths (−50…50). |
| `dashPattern` | array | no | Dash, gap … in widths; [] is solid. |
| `drawnWidth` | number | no | Line width in canvas points (0.5–40). |
| `endAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the end's ink sits on its point. |
| `endHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the end — the head. |
| `endHeadAngle` | number | no | The end head's own tip half-angle in degrees (15–60); unlinks the heads. |
| `endHeadLength` | number | no | The end head's own length in widths (2–10); unlinks the heads. |
| `fillColor` | string | no | A FILLED shape's own fill color: #RRGGBB or #RRGGBBAA (the alpha is the fill's opacity), light-canonical like `color` (`colorAppearance` applies to it too) — so a white box with a black border is ONE object. "line": no color of its own, the inside is the line's color again. Omitted on an add: with `color` given the inside is that color too; with neither, the shape takes the user's new-arrow style whole — normally the line's color, and when that style has a fill color the reply names it (`fillColor`). Omitted on a restyle: unchanged. Only a filled shape shows it; given for anything else it is refused. Needs a device with the `fillColor` capability. |
| `fillOpacity` | number | no | 0…1 — how opaque a filled shape's INSIDE is, apart from its line (overrides the alpha of `fillColor`). Without a fill color of its own the inside takes the line's color first, so `color` with `fillOpacity: 0.2` is a faint face in the line's color under a solid border. |
| `fromNewArrowStyle` | boolean | no | Take the user's new-arrow style (the default source). |
| `headAngle` | number | no | Half the angle at each head's tip, in degrees (15–60). |
| `headLength` | number | no | Head length in arrow widths (2–10). |
| `headsLinked` | boolean | no | Link (both heads take the start head's values) or unlink the heads. |
| `id` | string | no | A preset id from list_arrow_presets. |
| `keepsWidth` | boolean | no | Keep width when scaling (default true). |
| `layer` | string — `front`, `back` | no | Where an arrow in this style goes: front or back. |
| `name` | string | no | A preset name (any letter case) — or, when saving, the new preset's name. |
| `opacity` | number | no | 0…1. |
| `replace` | boolean | no | Overwrite the named preset's style instead of adding one. |
| `startAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the start's ink sits on its point. |
| `startHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the start. |

### `rename_arrow_preset`

Renames an arrow style preset. Name the preset by `id` (from list_arrow_presets — stable across renames and moves) or by `name` (any letter case); a name several presets share fails with ambiguousPreset and lists their ids. These are the user's DEVICE settings (app-wide on the connected device, not part of any document): no document is written and there is no undo step, and the user sees the change at once in every open Presets row. Needs a device with the `arrowPresetWrites` capability; `docId` only routes. REPLY: `{changed: {id, index, name}?, presets: [...]}` — `presets` is the resulting list exactly as list_arrow_presets reports it (`id`, `index`, `name`, `duplicateName` and every style field).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask (and holds `arrowId`). |
| `newName` | string | yes | The new name. |
| `id` | string | no | A preset id from list_arrow_presets. |
| `name` | string | no | A preset name (any letter case) — or, when saving, the new preset's name. |

### `delete_arrow_preset`

Deletes an arrow style preset (a built-in comes back with restore_arrow_presets). Name the preset by `id` (from list_arrow_presets — stable across renames and moves) or by `name` (any letter case); a name several presets share fails with ambiguousPreset and lists their ids. These are the user's DEVICE settings (app-wide on the connected device, not part of any document): no document is written and there is no undo step, and the user sees the change at once in every open Presets row. Needs a device with the `arrowPresetWrites` capability; `docId` only routes. REPLY: `{changed: {id, index, name}?, presets: [...]}` — `presets` is the resulting list exactly as list_arrow_presets reports it (`id`, `index`, `name`, `duplicateName` and every style field).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask (and holds `arrowId`). |
| `id` | string | no | A preset id from list_arrow_presets. |
| `name` | string | no | A preset name (any letter case) — or, when saving, the new preset's name. |

### `move_arrow_preset`

Moves an arrow style preset: to `toIndex` (0 = first), or `before` / `after` another preset (its id or name). Exactly one of the three. Name the preset by `id` (from list_arrow_presets — stable across renames and moves) or by `name` (any letter case); a name several presets share fails with ambiguousPreset and lists their ids. These are the user's DEVICE settings (app-wide on the connected device, not part of any document): no document is written and there is no undo step, and the user sees the change at once in every open Presets row. Needs a device with the `arrowPresetWrites` capability; `docId` only routes. REPLY: `{changed: {id, index, name}?, presets: [...]}` — `presets` is the resulting list exactly as list_arrow_presets reports it (`id`, `index`, `name`, `duplicateName` and every style field).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask (and holds `arrowId`). |
| `after` | string | no | Another preset (id or name): move just after it. |
| `before` | string | no | Another preset (id or name): move just before it. |
| `id` | string | no | A preset id from list_arrow_presets. |
| `name` | string | no | A preset name (any letter case) — or, when saving, the new preset's name. |
| `toIndex` | integer | no | The position to move to, 0-based. |

### `restore_arrow_presets`

Brings the built-in arrow presets back as they shipped (an edited one is reset where it stands, a deleted one returns at the front); the user's own presets are kept — the app's "Restore built-in presets". These are the user's DEVICE settings (app-wide on the connected device, not part of any document): no document is written and there is no undo step, and the user sees the change at once in every open Presets row. Needs a device with the `arrowPresetWrites` capability; `docId` only routes. REPLY: `{changed: {id, index, name}?, presets: [...]}` — `presets` is the resulting list exactly as list_arrow_presets reports it (`id`, `index`, `name`, `duplicateName` and every style field).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask (and holds `arrowId`). |

### `get_new_arrow_style`

Reads the user's NEW-ARROW STYLE — what their Arrow tool draws now, and what add_arrow's omitted fields take. Never writes. Needs a device with the `arrowPresetWrites` capability; `docId` only routes. REPLY: `{newArrowStyle: {…}}` with every style field, as list_arrow_presets reports a preset, plus `color`, `opacity` and — when the style has a fill color of its own — `fillColor`, `fillOpacity`.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask (and holds `arrowId`). |

### `set_new_arrow_style`

Sets the user's NEW-ARROW STYLE — what their Arrow tool draws next — to `preset` (id or name) and/or the style fields given; what is not given stays — the color too with a `preset`, which holds none (`color` is light-canonical, `colorAppearance: "dark"` for a dark-authored hex). `fillColor` / `fillOpacity` set the color the tool's FILLED shapes get inside (`fillColor: "line"`: the line's). Use it to prepare the Arrow tool for the user. These are the user's DEVICE settings (app-wide on the connected device, not part of any document): no document is written and there is no undo step, and the user sees the change at once in the Arrow tool. Needs a device with the `arrowPresetWrites` capability; `docId` only routes. REPLY: `{newArrowStyle: {…}}`, the style now set.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any document (its id, or its name when no other document has that name); it only picks the device to ask (and holds `arrowId`). |
| `color` | string | no | #RRGGBB or #RRGGBBAA, light-canonical (see colorAppearance). |
| `colorAppearance` | string — `light`, `dark` | no | "dark" when `color` was chosen for a dark page. |
| `cornerJoin` | string — `round`, `miter`, `bevel` | no | How corners turn: round (default), miter (sharp) or bevel. |
| `cornerMiterLimit` | number | no | A sharp corner's limit in half widths (1–20). |
| `dashAlignment` | string — `fitGaps`, `fitPattern`, `exact` | no | How the dash pattern is laid along the shaft (see add_arrow). |
| `dashAnchor` | string — `start`, `end`, `center` | no | Where an exact pattern starts. |
| `dashCorners` | boolean | no | The fit modes' Corners switch (see add_arrow). |
| `dashEndsOn` | string — `dash`, `gap`, `halfDash` | no | What a fitted shaft's ends finish on. |
| `dashOffset` | number | no | The pattern's offset in widths (−50…50). |
| `dashPattern` | array | no | Dash, gap … in widths; [] is solid. |
| `drawnWidth` | number | no | Line width in canvas points (0.5–40). |
| `endAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the end's ink sits on its point. |
| `endHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the end — the head. |
| `endHeadAngle` | number | no | The end head's own tip half-angle in degrees (15–60); unlinks the heads. |
| `endHeadLength` | number | no | The end head's own length in widths (2–10); unlinks the heads. |
| `fillColor` | string | no | A FILLED shape's own fill color: #RRGGBB or #RRGGBBAA (the alpha is the fill's opacity), light-canonical like `color` (`colorAppearance` applies to it too) — so a white box with a black border is ONE object. "line": no color of its own, the inside is the line's color again. Omitted on an add: with `color` given the inside is that color too; with neither, the shape takes the user's new-arrow style whole — normally the line's color, and when that style has a fill color the reply names it (`fillColor`). Omitted on a restyle: unchanged. Only a filled shape shows it; given for anything else it is refused. Needs a device with the `fillColor` capability. |
| `fillOpacity` | number | no | 0…1 — how opaque a filled shape's INSIDE is, apart from its line (overrides the alpha of `fillColor`). Without a fill color of its own the inside takes the line's color first, so `color` with `fillOpacity: 0.2` is a faint face in the line's color under a solid border. |
| `headAngle` | number | no | Half the angle at each head's tip, in degrees (15–60). |
| `headLength` | number | no | Head length in arrow widths (2–10). |
| `headsLinked` | boolean | no | Link (both heads take the start head's values) or unlink the heads. |
| `keepsWidth` | boolean | no | Keep width when scaling (default true). |
| `layer` | string — `front`, `back` | no | Where an arrow in this style goes: front or back. |
| `opacity` | number | no | 0…1. |
| `preset` | string | no | A preset (id or name) whose whole style is the base; the style fields override it. |
| `startAnchor` | string — `endsAtPoint`, `centeredOnPoint` | no | Where the start's ink sits on its point. |
| `startHead` | string — `roundEnd`, `flatEnd`, `openChevron`, `openChevronRoundTip`, `openChevronRoundWings`, `openChevronRound`, `filledTriangle`, `filledTriangleRoundTip`, `filledTriangleRoundWings`, `filledTriangleRound` | no | The shape at the start. |

---

## Formulas — reference

### `list_formulas`

Lists a document's formula objects, one per formula — measured by a connected InfinitySketch device with the `formulas` capability, which typesets each one (noDeviceAvailable if none). Never writes. A `$…$` formula inside a text is part of that text (list_texts' `inlineMath`), not listed here.

REPLY: an ARRAY of `{id, latex, typeset, message?, canvasBounds, canvasBaseline, canvasAxis?, fontSize, color?, opacity, pinned, layer, tags, anchor?}`. `latex` is the source as stored. `typeset` false means the engine cannot set it: the app shows the source as plain text and `message` is the parser's reason — fix it with edit_formula. `canvasBounds` is [left, top, width, height], the canvas-space bounding box of the typeset box as drawn (rotation and scale included), and `canvasBaseline` the canvas point at the left end of its baseline. `canvasAxis` is the canvas point at the left end of its MATH AXIS — the height a fraction's bar and the middle of `=` lie at, a quarter of the font size above the baseline — for a bar or a second formula set beside it; absent when `typeset` is false and from an app before 2.6. `fontSize` is in points. `color` is light-canonical `#RRGGBBAA`, absent for Automatic (the paper's label color). `layer` is `front` or `back`. `anchor` is the picked `{row, column}` — the point of the box that stays put when the source or size changes — absent for automatic (the left end of the baseline).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to read. |
| `fields` | array | no | Only these fields of each entry, e.g. ["id", "text", "canvasBounds"]; `id` is always kept. Omitted: every field. |
| `ids` | array | no | Only these elements (their ids). Omitted: every element. |
| `match` | string — `any`, `all` | no | With `tags`: `any` (default) — at least one of them; `all` — every one. |
| `tags` | array | no | Only elements carrying these tags (see `match`). With `ids` as well, an element must satisfy both. |

### `add_formula`

Places a formula object: ONE LaTeX formula per object, typeset by the app — what its Formula button makes. Write `latex` WITHOUT `$` markers: `\frac{a}{b}`, not `$\frac{a}{b}$`. A formula inside a sentence is not this: it is a text with `inlineMath: true` (add_text), with each formula between `$` signs. `canvasX` and `canvasY` are the LEFT END OF THE BASELINE, so formulas placed at the same `canvasY` sit on one line, as text does. `fontSize` is the point size it is typeset at (1–2000); omitted, the user's text size, else 20. `placeBy` makes the coordinates name another point of the box — its center, its right end — so a centered formula is one call. `anchor` is the point that stays put when the source or size changes LATER (automatic: the left end of the baseline). `color` is light-canonical `#RRGGBB` or `#RRGGBBAA` (`colorAppearance: "dark"` for a dark-authored hex); omitted, the user's text color, else Automatic — black on light paper, white on dark. A source that does not typeset is STORED and reported (`typeset: false` with the parser's `message`), shown as its source text until you correct it with edit_formula. A blank source fails with emptyFormula, one longer than 4000 UTF-16 code units (most characters count 1, an emoji 2) with formulaTooLong, a `fontSize` outside 1–2000 with invalidFontSize. Goes on top of Front objects (or `layer: "back"`). REQUIRES a device with the `formulas` capability.

REPLY: one JSON object `{id, typeset, message?, canvasBounds, canvasBaseline, canvasAxis?, seq}` — `canvasBounds` is [left, top, width, height] of the typeset box as drawn, `canvasBaseline` the point at the left end of its baseline and `canvasAxis` the point at the left end of its math axis (where a fraction's bar lies; absent when it does not typeset), in canvas space. `dryRun: true` MEASURES without adding: `{typeset, message?, canvasBounds, canvasBaseline, canvasAxis?, dryRun: true}`, nothing written, no undo step. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes | Canvas x-coordinate of the left end of the baseline (or of the point `placeBy` names). |
| `canvasY` | number | yes | Canvas y-coordinate of the baseline (or of the point `placeBy` names). |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `latex` | string | yes | The LaTeX source of ONE formula, without `$` markers, at most 4000 UTF-16 code units (most characters count 1, an emoji 2). |
| `anchor` | — | no | The point of the formula's box that stays put when its source or size changes LATER: {row: "top"\|"middle"\|"baseline"\|"bottom", column: "left"\|"center"\|"right"}, or "automatic" (the default: the left end of the baseline). {row: "baseline", column: "center"} keeps a centered formula centered when its source grows; a right column grows to the left. It moves nothing by itself and does not say where the formula is placed — that is `placeBy`. list_formulas reports it. Needs a device with the `formulaAnchor` capability. |
| `color` | string | no | #RRGGBB or #RRGGBBAA, light-canonical (see colorAppearance). Default: the user's text color, else Automatic. |
| `colorAppearance` | string — `light`, `dark` | no | "dark" when `color` (and the colors named in the source) were chosen for a dark page. Default light. |
| `dryRun` | boolean | no | true: measure the formula as this call would place it — the reply has its canvasBounds and canvasBaseline and dryRun: true — and write NOTHING. Needs a device. |
| `fontSize` | number | no | Point size the formula is typeset at, 1–2000. Default: the user's text size, else 20. |
| `layer` | string — `front`, `back` | no | front (above the strokes, the default) or back (behind strokes and grids). |
| `placeBy` | object | no | Which point of the box `canvasX` / `canvasY` name: {row: "top"\|"middle"\|"bottom"\| "baseline", column: "left"\|"center"\|"right"} — {row: "top", column: "center"} centers the box under the point, {row: "middle", column: "right"} ends it there. `baseline` is a point ON the first line's baseline (its left end, middle or right end). Default: the left end of the baseline. The box is the one the listing reports as `canvasBounds`. Needs a device with the `placeBy` capability. |
| `styleBase` | string — `user`, `factory` | no | Where every style field you leave out comes from. user (default): the user's own current style — right when you draw beside the user. factory: the app's built-in style, the same on every device whatever the user has set — right for a script, which otherwise draws differently after the user changed their tool. Needs a device with the `styleBase` capability. |
| `tags` | array | no | Durable tags for the new formula (see tag_elements); find it again later with find_elements. |

### `edit_formula`

Changes one formula object (list_formulas' `id`): any of `latex` (WITHOUT `$` markers), `fontSize` (points, 1–2000), `color` (light-canonical; `colorAppearance` only together with `color`), `anchor` and a new place (`canvasX` and/or `canvasY`, naming the left end of the baseline as shown or the point `placeBy` says, whatever transform the formula carries) — give at least one. Without a new place the formula's ANCHOR stays where it is on the canvas — automatic: the LEFT END OF THE BASELINE — also when the formula is rotated or scaled, so a longer source grows along its baseline (to the right on an unrotated formula with the automatic anchor). An `anchor` given in the same call is the one that stays put; alone it moves nothing. A source that does not typeset is stored and reported as on add_formula. formulaNotFound for an unknown id, invalidFontSize for a size outside 1–2000. An edit that changes nothing writes nothing. REQUIRES a device with the `formulas` capability.

REPLY: `{id, typeset, message?, canvasBounds, canvasBaseline, canvasAxis?, seq}` as add_formula's; an edit that changed nothing has `unchanged: true` and no `seq`. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `id` | string | yes | The formula (list_formulas' or add_formula's `id`). |
| `anchor` | — | no | The point of the formula's box that stays put when its source or size changes LATER: {row: "top"\|"middle"\|"baseline"\|"bottom", column: "left"\|"center"\|"right"}, or "automatic" (the default: the left end of the baseline). {row: "baseline", column: "center"} keeps a centered formula centered when its source grows; a right column grows to the left. It moves nothing by itself and does not say where the formula is placed — that is `placeBy`. list_formulas reports it. Needs a device with the `formulaAnchor` capability. |
| `canvasX` | number | no | A new canvas x-coordinate for the left end of the baseline as shown (or for the point `placeBy` names). Needs a device with the `placeBy` capability. |
| `canvasY` | number | no | A new canvas y-coordinate for the baseline as shown (or for the point `placeBy` names). Needs a device with the `placeBy` capability. |
| `color` | string | no | #RRGGBB or #RRGGBBAA, light-canonical (see colorAppearance). |
| `colorAppearance` | string — `light`, `dark` | no | "dark" when `color` was chosen for a dark page. Default light. Only with `color`. |
| `fontSize` | number | no | The new point size, 1–2000. |
| `latex` | string | no | The new LaTeX source, without `$` markers, at most 4000 UTF-16 code units (most characters count 1, an emoji 2). |
| `placeBy` | object | no | Which point of the box `canvasX` / `canvasY` name: {row: "top"\|"middle"\|"bottom"\| "baseline", column: "left"\|"center"\|"right"} — {row: "top", column: "center"} centers the box under the point, {row: "middle", column: "right"} ends it there. `baseline` is a point ON the first line's baseline (its left end, middle or right end). Default: the left end of the baseline. The box is the one the listing reports as `canvasBounds`. Needs a device with the `placeBy` capability. |

### `remove_formula`

Removes a formula object from a document by id (from list_formulas or add_formula). Done by the SERVER, so it needs no connected device and works on a document nobody has open. formulaNotFound when no formula has that id. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `id` | string | yes | The id of the formula to remove, from list_formulas. |

---

## Grids — reference

### `list_grids`

Lists a document's grids, one per grid, as {id, type, spacing, snap, rotation, offset, pivot, color, thickness, visible, enabled, families} — authored by a connected InfinitySketch device. `type` is one of "grid"/"horizontal"/"vertical"/"isometric"; `color` is "#RRGGBBAA" hex. `visible` (drawn) and `enabled` (snapped-to) are independent — check both. `families` are the derived line families (from GridGeometry), the same vocabulary render_sketch reports, so a grid's id here is what snap_points' gridIds and transform_strokes' snapTo refer to. REQUIRES a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. Returns the device's listing verbatim as text; this call never writes to the document. unknownDoc if the document doesn't exist.

REPLY: an ARRAY of `{id, type, spacing, snap, rotation, offset, color, thickness, visible, enabled, families, tags}` in DRAW order, where each family is `{id, label, normal, lineAngleDeg, phase, drawSpacing, snapSpacing}` and `tags` is the grid's durable tags (empty unless you set them with add_grid/update_grid).

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to list grids from. |

### `add_grid`

Adds a new grid to a document, authored by a connected InfinitySketch device. Every field is optional and defaults to the app's own new-grid defaults (spacing 20, snap 1, type "grid", color a translucent blue, thickness 1, rotation 0, offset [0, 0]) EXCEPT `visible` and `enabled`, which default to true — a grid an agent adds is usable immediately, unlike the app's own hidden-by-default "Add Grid" affordance which the user then configures. `snap` is a MULTIPLIER of `spacing`, not a distance — real snap distance is spacing × snap. Returns the new grid's id. Requires a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. unknownDoc if the document doesn't exist; invalidSpec if `color` isn't valid hex or `type` isn't one of the four recognized strings. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `color` | string | no | "#RRGGBBAA" or "#RRGGBB" hex. Defaults to a translucent blue. Literal: drawn identically in light and dark (grid colours never convert). |
| `enabled` | boolean | no | Whether strokes snap to the grid. Defaults to true. |
| `offset` | array | no | The lattice phase [x, y]. Defaults to [0, 0]. |
| `rotation` | number | no | Rotation in degrees. Defaults to 0. |
| `snap` | number | no | A MULTIPLIER of spacing, not a distance — real snap distance is spacing × snap. Defaults to 1. |
| `spacing` | number | no | Line spacing in canvas points. Defaults to 20. |
| `tags` | array | no | Durable tags for this grid, so you can find it again in a later session — and group it with the strokes you draw against it. REPLACES the grid's tags; [] clears them. Grids do NOT appear in find_elements; read them back from list_grids. list_tags reports how many grids carry each tag. |
| `thickness` | number | no | Line thickness. Defaults to 1. |
| `type` | string — `grid`, `horizontal`, `vertical`, `isometric` | no | The grid's lattice type. Defaults to "grid". |
| `visible` | boolean | no | Whether the grid is drawn. Defaults to true. |

### `update_grid`

Modifies an existing grid's supplied fields only (present-only), authored by a connected InfinitySketch device. Same field vocabulary as add_grid. If the grid has a pivot (set via set_grid_origin or the app's tap-to-pick-origin) and `type`/`spacing`/`rotation` changes, the offset is automatically re-reduced so the lattice keeps passing through that pivot. Requires a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. gridNotFound if no grid has that id; unknownDoc if the document doesn't exist; invalidSpec if `color`/ `type` aren't recognized. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `id` | string | yes | The id of the grid to modify, as returned by add_grid/list_grids. |
| `color` | string | no | "#RRGGBBAA" or "#RRGGBB" hex. Literal: drawn identically in light and dark (grid colours never convert). |
| `enabled` | boolean | no | Whether strokes snap to the grid. |
| `offset` | array | no | The lattice phase [x, y]. |
| `rotation` | number | no | Rotation in degrees. |
| `snap` | number | no | A MULTIPLIER of spacing, not a distance — real snap distance is spacing × snap. |
| `spacing` | number | no | Line spacing in canvas points. |
| `tags` | array | no | Durable tags for this grid, so you can find it again in a later session — and group it with the strokes you draw against it. REPLACES the grid's tags; [] clears them. Grids do NOT appear in find_elements; read them back from list_grids. list_tags reports how many grids carry each tag. |
| `thickness` | number | no | Line thickness. |
| `type` | string — `grid`, `horizontal`, `vertical`, `isometric` | no | The grid's lattice type. |
| `visible` | boolean | no | Whether the grid is drawn. |

### `remove_grid`

Removes a grid from a document by its id, authored by a connected InfinitySketch device. The grid array may legitimately reach zero, as in the app. gridNotFound if no grid has that id; unknownDoc if the document doesn't exist. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `id` | string | yes | The id of the grid to remove, as returned by add_grid/list_grids. |

### `reorder_grids`

Sets the draw order (z-order) of a document's grids, authored by a connected InfinitySketch device. `orderedIds` must be a full permutation of the document's current grid ids (as returned by list_grids) — the grids draw, and list_grids reports them, in this sequence. Requires a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. unknownDoc if the document doesn't exist; gridNotFound/ invalidSpec if orderedIds isn't a valid permutation of the document's grid ids. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `orderedIds` | array | yes | The grid ids (as returned by list_grids/add_grid), in the desired draw order — a full permutation of the document's current grid ids. |

### `set_grid_origin`

Sets a grid's pivot to an EXACT canvas coordinate — the programmatic equivalent of the app's tap-to-pick-origin gesture — so the lattice passes through (canvasX, canvasY): the offset is recomputed so the grid stays anchored there. No snap — use snap_points first if you want a lattice point. Authored by a connected InfinitySketch device. gridNotFound if no grid has that id; unknownDoc if the document doesn't exist. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes | Canvas-space x the lattice should pass through. |
| `canvasY` | number | yes | Canvas-space y the lattice should pass through. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `id` | string | yes | The id of the grid to set the origin of, as returned by add_grid/list_grids. |

### `snap_points`

Where could these points snap to? Returns CANDIDATES — it never moves anything, and it never decides for you. Each candidate is either a LINE (one grid family: it constrains ONE direction, so a horizontal wire can snap its y-coordinate and keep its x-coordinate) or an INTERSECTION of two non-parallel families, which MAY come from two DIFFERENT grids — the 20pt grid's vertical crossing the 5pt grid's horizontal is a real point. Every candidate names its parent grid(s): gridId, familyId, label, lineAngleDeg, spacing, snapSpacing, visible, enabled, thickness, color — use gridId/familyId with transform_strokes' snapTo once you've picked one.

THE LIST IS ORDERED BY DISTANCE, AND DISTANCE IS NOT A RECOMMENDATION. Measured on the factory document, for a point near (103, 92) the top THREE candidates are the invisible, DISABLED 1pt grid's — at distance 0.2 ("snap to where you already are") — and the candidate an agent actually wants, the VISIBLE 20×20 intersection at (100, 100), is LAST, at distance 8.43. Grabbing candidates[0] lands a schematic between the lines a human can see — that is exactly what happened to a real agent. For LAYOUT, prefer candidates whose parents are `visible`; the finest enabled grid is usually invisible.

maxCandidates (default 64) is a SAFETY VALVE, not a working parameter: truncation drops the FARTHEST candidates, which are usually the coarse VISIBLE ones you want — lowering it can silently delete the answer you need. REQUIRES a connected device — fails with noDeviceAvailable if none is connected and deviceTimeout if it doesn't respond in time. Read-only: no write, no seq bump.

OBJECTS: pass objects: true to also get the points of the drawing itself within objectRadius (canvas points, default 50) — stroke ends, midpoints, crossings of two strokes, where a stroke crosses a grid line, the corners, edge middles and center of images and texts, and text baselines. They come back in a separate objectCandidates list, ordered by distance, each naming the element(s) it belongs to by the same ids list_strokes, list_texts and list_images report — so you can connect a new line to a SPECIFIC stroke's end. Needs a device with the snapObjects capability (noDeviceAvailable otherwise).

REPLY: an ARRAY, one entry per point you asked about, each `{canvasPoint, candidates}` where a candidate is `{canvasPosition, distance, kind, parents}` — `kind` is the sort of snap (a grid line, or an intersection of two families) and `parents` names the grid(s) and families it came from. With objects: true each entry also carries `objectCandidates`, each `{canvasPosition, distance, kind, elementIds}` plus `gridId` and `familyId` for a stroke × grid-line crossing — `kind` is one of endpoint, midpoint, strokeIntersection, gridIntersection, boxCorner, boxEdgeMiddle, boxCenter, textBaseline, arrowPoint (an arrow's corner or smooth point between its ends), segmentMiddle (the middle of one of an arrow's segments). An arrow's ends and middle report as endpoint and midpoint. A formula's box points report as boxCorner / boxEdgeMiddle / boxCenter and its baseline as textBaseline, like a text's.

| Argument | Type | Required | Description |
|---|---|---|---|
| `canvasPoints` | array | yes | Canvas-space [x, y] points to find snap candidates for. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to query. |
| `gridIds` | array | no | Consider only these grids (ids from render_sketch's metadata) — for the grid candidates and for objectCandidates' grid-line crossings. Default: all of them, including invisible and disabled ones. |
| `maxCandidates` | integer | no | Per point; default 64. The cap drops the FARTHEST candidates (applies to each list). |
| `objectRadius` | number | no | Canvas points around each point to look for objectCandidates in; default 50. |
| `objects` | boolean | no | Also return objectCandidates: the points of strokes, images and texts near each point. Default false. |

---

## Elements — reference

### `tag_elements`

Give elements durable TAGS, so you can find your own work again later — the strokes that make up a roof, the series of markers on a plot, the text that titles a chart. Tags live in the DOCUMENT, so they outlast this task, this session and this agent, which the ids returned by draw_strokes do not.

THE POINT: with a tag you can update your own work in place (find_elements -> the tools that take ids) instead of deleting and redrawing, which is what destroys the user's own annotations and hand-adjusted spacing.

Many-to-many: an element carries any number of tags and a tag covers any number of elements, so overlapping sets are fine — the strokes of "sky" can also be "background". `mode` is add (default), remove, or replace; `replace` with an empty `tags` clears. Tags are 1-128 characters, at most 32 per element; use whatever reads well ("roof", "fft.axis.h", "Achse H"). Clones inherit their tags, so a duplicated roof tile is still part of the roof. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | Element ids (stroke, text, image, arrow or formula id — a formula's needs a device with the `formulas` capability). Any number. |
| `mode` | string — `add`, `remove`, `replace` | no | add (default) / remove / replace. replace with an empty tags clears. |
| `tags` | array | no | The tags to add, remove, or replace with. |

### `find_elements`

Resolve TAGS to element ids, so you can act on them with any tool that takes ids. Read-only and cheap: no document payload comes back, just ids.

Ids come back in DOCUMENT order — strokes in drawing order, then texts, then images, then arrows, then formulas — so a tagged series is returned in a stable, meaningful sequence.

`match: "all"` keeps only the elements that carry EVERY tag you name — a section is "everything tagged `sheet` and `loop`". `groupBy: "kind"` answers by kind, under the argument names the tools that act on elements take, so the reply can be handed on to transform_elements, select_elements or copy_elements as it is. Either needs a device with the `tagQueries` capability.

A tag whose elements no longer exist is simply ABSENT from the reply rather than a dangling id, so an empty answer means "those elements are gone", not "the lookup failed". Tags are set with tag_elements, or at creation time by draw_strokes / add_text / add_image / add_arrow / add_formula / fill_region / draw_dots. Use list_tags to see what a document already has.

REPLY: by default an OBJECT mapping each tag you asked for to an ARRAY of element ids, e.g. `{"roof": ["id1", "id2"]}`. A tag with no live elements is ABSENT from the object rather than present-and-empty, so check for the key before indexing it. With `groupBy: "kind"` the object is `{"strokeIds": [], "textIds": [], "imageIds": [], "arrowIds": [], "formulaIds": []}` — every key present, each holding the matching elements of that kind.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to query. |
| `tags` | array | yes | The tags to resolve. |
| `groupBy` | string — `tag`, `kind` | no | tag (default): `{tag: [ids]}`. kind: `{strokeIds, textIds, imageIds, arrowIds, formulaIds}`. |
| `match` | string — `any`, `all` | no | any (default): an element carrying at least one of `tags`. all: only elements carrying every one of them. |

### `list_tags`

Every tag in a document, with how many live things carry it, split by family. Read-only.

This is how you pick up work you did earlier: the ids you were handed are gone, and guessing a tag is indistinguishable from the tag having been deleted. Start here, then find_elements to turn a tag into ids.

READ THE `grids` COUNT. Grids carry tags too, but find_elements returns ELEMENT ids only and never a grid — so a tag with `grids` above zero has a lattice in it that resolving the tag will not hand you. Read it back from list_grids, and change it with update_grid.

REPLY: an OBJECT mapping each tag to `{"elements": N, "grids": M}` — live elements and grids carrying it, e.g. `{"roof": {"elements": 7, "grids": 0}, "elevation": {"elements": 12, "grids": 1}}`. `{}` means nothing is tagged yet.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to query. |

### `transform_elements`

Move, scale or rotate named strokes, texts, images, arrows (`arrowIds`) AND formulas (`formulaIds`) together — on ANY document, open or not. This is how you reposition a placed image: transform_strokes takes strokes only, and edit_text can move a text but not turn or resize it, so before this an image could be named, pinned, reordered, copied and deleted but never nudged without the document being open and a live selection running.

Ops are named, never a raw matrix, and mean exactly what they mean on transform_strokes: `scale` then `rotate`, both about `anchor`, then `translate`. `anchor` defaults to the centre of the whole set's bounding box across all three kinds. Identity survives — a stroke keeps its id and its width-edit history, texts and images keep theirs; this is a MOVE, not a copy.

An ARROW is baked: its points move; a `scale` changes its drawnWidth only when its `keepsWidth` is false (list_arrows reports both afterwards — `drawnWidth` and `unscaledWidth`); with keepsWidth true (the default) width, heads and dashes stay. ATOMIC: every id must resolve or nothing moves, so a set can never end up sheared half-way. Use transform_strokes when you want grid snapping (`snapToGrid` / `snapTo`), which is stroke-lattice specific and stays there. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `arrowIds` | array | no | Arrow ids, as returned by list_arrows. An arrow's transform is baked into its points, so its heads never skew. A scale changes its WIDTH only when the arrow's `keepsWidth` is false (list_arrows reports it; true by default, so a scaled arrow keeps its width). |
| `canvasAnchor` | array | no | [x, y]. Defaults to the centre of the whole set's bounding box. |
| `canvasTranslate` | array | no | [dx, dy] in canvas points. |
| `formulaIds` | array | no | Formula ids, as returned by list_formulas. Needs a device with the `formulas` capability. |
| `imageIds` | array | no | Placed-image ids, as returned by list_images. |
| `positionsOnly` | boolean | no | true: each element is MOVED so that the centre of its box goes where scale / rotate / canvasTranslate take it, and keeps its own size, shape and turn — labels, dots and rings that follow a chart made narrower. To scale some elements (the curves) and only move the others, make two calls with the SAME canvasAnchor (in one batch): the default anchor is the middle of the elements a call names. |
| `rotate` | number | no | Degrees about the anchor; positive = clockwise on screen. |
| `scale` | array | no | [sx, sy] about the anchor; non-zero. |
| `strokeIds` | array | no | Stroke ids, as returned by list_strokes or draw_strokes. |
| `textIds` | array | no | Placed-text ids, as returned by list_texts. |

### `reset_element_transforms`

Put placed texts, images and formulas back to their ORIGINAL SIZE, unrotated and unskewed, WHERE THEY ARE — the agent door onto the app's "Reset image transforms" and "Reset text transforms" selection-menu items, and the same implementation, so the two cannot disagree. An image keeps its CENTER where it is shown; a text keeps its ANCHOR point (the `anchor` list_texts reports, or the automatic one on its first baseline); a formula keeps the left end of its baseline (`formulaIds` need a device with the `formulas` capability). Only the transform changes — content, style, anchor and wrap width stay. Works on any document, open or not.

ATOMIC: every id must resolve or nothing is reset. When every named element is already untransformed (a plain move at most), NOTHING is written and the reply says so. Strokes are not touched: to undo a stroke's scaled ink width use restore_stroke_widths, and to move or turn anything use transform_elements. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `formulaIds` | array | no | Formula ids, as returned by list_formulas. |
| `imageIds` | array | no | Placed-image ids, as returned by list_images. |
| `textIds` | array | no | Placed-text ids, as returned by list_texts. |

### `reorder_elements`

Sets the z-order (draw order) of named strokes/texts/images/arrows/formulas within ONE document — bring-to-front or send-to-back, authored by a connected InfinitySketch device. At least one of `strokeIds`/`textIds`/`imageIds`/`arrowIds`/ `formulaIds` is required (`formulaIds` need a device with the `formulas` capability). `mode` selects the direction: "front" moves the named elements to the top of the draw order, "back" to the bottom. A stroke moves among the strokes. A text, image, arrow or formula moves to the top (or bottom) of the LAYER it paints in, above (or below) every object of that layer WHATEVER ITS KIND — texts, images, arrows and formulas share one order. The document paints in LAYERS, bottom to top: pinned images, back objects (texts/images/arrows/formulas whose `layer` is "back"), the grid, strokes, front objects — this tool never moves anything between layers. list_texts/list_images/list_arrows/list_formulas report each object's `layer`; set_layer changes it, and set_pinned moves an image into or out of the pinned-images layer. REQUIRES a connected device with the reorderElements capability — fails with noDeviceAvailable if none is connected, deviceTimeout if it doesn't respond in time, unknownDoc if the document doesn't exist, and deviceFailed: <reason> (e.g. elementNotFound) for an unknown id. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `mode` | string — `front`, `back` | yes | "front" moves the named elements to the top of the draw order, "back" to the bottom — strokes among the strokes, each text, image, arrow or formula within the layer it paints in. |
| `arrowIds` | array | no | Arrow ids to reorder, from list_arrows. |
| `formulaIds` | array | no | Formula ids to reorder, from list_formulas. |
| `imageIds` | array | no | Placed-image ids to reorder, from list_images. |
| `strokeIds` | array | no | Stroke ids to reorder, from list_strokes/get_strokes. |
| `textIds` | array | no | Placed-text ids to reorder, from list_texts. |

### `set_layer`

Moves placed texts, images, arrows and formulas into the front object layer (above the strokes) or the back one (behind strokes and grids) — the app's Layer card. Each one that changes layer lands on TOP of its new layer; one already there stays where it is. `ids` may mix text, image, arrow and formula ids (a formula's needs a device with the `formulas` capability). A pinned image paints in the pinned-images layer whatever its layer, and returns to this one when unpinned (set_pinned). Atomic: an unknown id fails with elementNotFound and nothing moves. REQUIRES a connected device with the objectLayerWrites capability. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | Text, image, arrow and/or formula ids — a non-empty list. |
| `layer` | string — `front`, `back` | yes | front or back. |

### `set_pinned`

Sets the `pinned` flag on the named placed texts, images, arrows and/or formulas of a document. `ids` may mix their ids (as returned by list_texts/list_images/list_arrows/list_formulas and the add_ tools). A pinned element is protected from the user's touches (move, delete, transform). A pinned IMAGE also paints in the pinned-images layer, beneath everything but the paper, and returns to its own layer when unpinned; a pinned text, arrow or formula stays where it paints. Server-side, no device needed. Atomic: if any id isn't a text, image, arrow or formula in the document it fails with elementNotFound and nothing changes. unknownDoc if the document doesn't exist. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to modify. |
| `ids` | array | yes | Ids of the placed texts/images/arrows/formulas to (un)pin — a non-empty list. |
| `pinned` | boolean | yes | true to pin, false to unpin. |

### `copy_elements`

Copies named strokes/texts/images/arrows/formulas from document `source` INTO document `target`, as FRESH clones (fresh ids) — unlike merge_docs, elements are never deduped by identity, so copying the same source element twice yields two distinct clones. `source` is left untouched; `target` gains the copies, texts, images, arrows and formulas keeping the order they had among each other. `source` and `target` MAY BE THE SAME document: the clones then lie exactly on their originals, so move them (transform_elements) or change them next.

PLACE THE CLONES IN THE SAME CALL: `scale`, `rotate` (both about `canvasAnchor`) and `canvasTranslate` are transform_elements' operations, applied to the clones only; `tags` names them; `scaleWidths: true` lets the arrows' line widths follow the scale. To put a symbol's pin on a point P: `canvasAnchor` = the pin's place in the source, `canvasTranslate` = P minus that place. These need a device with the `copyTransform` capability.

At least one of `strokeIds`/ `textIds`/`imageIds`/`arrowIds`/`formulaIds` is required (`formulaIds` need a device with the `formulas` capability). REQUIRES a connected device with the copyElements capability — fails with noDeviceAvailable if none is connected, sourceNotFound / targetNotFound if either document is absent, and deviceFailed: elementNotFound if an id isn't found in `source`. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

REPLY: the clones' NEW ids, as `createdStrokeIds`, `createdTextIds`, `createdImageIds`, `createdArrowIds` and `createdFormulaIds` — deliberately not `strokeIds`/`textIds`/`imageIds`/`arrowIds`/`formulaIds`, which are this tool's ARGUMENTS and name the elements in the SOURCE.

| Argument | Type | Required | Description |
|---|---|---|---|
| `source` | string | yes | The document to copy FROM (left unchanged). |
| `target` | string | yes | The document to copy INTO (gains the clones). |
| `arrowIds` | array | no | Arrow ids to clone, from list_arrows. |
| `canvasAnchor` | array | no | [x, y], the fixed point of `scale` and `rotate`, in the SOURCE's coordinates (where the clones lie before they move). Defaults to the centre of the clones' bounding box. |
| `canvasTranslate` | array | no | [dx, dy] the clones are moved by, last. Without it they lie at their sources' coordinates. |
| `formulaIds` | array | no | Formula ids to clone, from list_formulas. |
| `imageIds` | array | no | Placed-image ids to clone, from list_images. |
| `rotate` | number | no | Degrees the clones are turned about `canvasAnchor`, after the scale; positive = clockwise on screen. |
| `scale` | array | no | [sx, sy] applied to the CLONES about `canvasAnchor`; non-zero. A negative factor mirrors. |
| `scaleWidths` | boolean | no | true: the cloned arrows' line widths follow `scale` (heads and dashes are in widths and follow too), whatever their keepsWidth — which is left as it was. Default false: each arrow follows its own keepsWidth. A stroke's ink always scales with it. |
| `strokeIds` | array | no | Stroke ids to clone, from list_strokes/get_strokes. |
| `tags` | array | no | Tags every clone gets, on top of the ones it inherits from its source. |
| `textIds` | array | no | Placed-text ids to clone, from list_texts. |

### `batch`

Several writes to ONE document as ONE edit: each op is an ordinary tool call (`{tool, arguments}`), run in order on a working copy of the document, and the result is written once. The user's canvas changes once, the user gets ONE undo step for the lot (as does undo_last_edit), and there is one `seq`. Use it for anything made of many elements — a chart, a circuit, clearing a section and drawing it again — instead of hundreds of single calls.

ATOMIC: if any op fails, NOTHING is written and the error names the op. An op sees what the ops before it did, so you can add a text and list_texts after it. An op can USE what an earlier op made or found: an argument value `{"fromOp": 0, "field": "createdArrowIds"}` is replaced, before the op runs, by that field of op 0's result (the fields its entry in `results` will have: `id`, `createdArrowIds`, `createdTextIds`, `arrowIds` of a find_elements, `canvasBounds` …); `"index": 2` picks one entry of a list. Inside a list such a value is spliced in, so `arrowIds: [{"fromOp": 0, "field": "createdArrowIds"}, {"fromOp": 3, "field": "id"}]` is one flat list. So copy_elements and then restyle_arrows of its copies is ONE batch. A field the earlier result does not have fails the batch, naming it. Each op's `arguments` are the tool's own; leave `docId` out (it is this batch's document; `target` for copy_elements, whose `source` may be any document). Tools a batch takes: add_arrow, add_formula, add_grid, add_image, add_shape, add_text, copy_elements, delete_strokes, draw_dots, draw_strokes, edit_formula, edit_text, fill_region, find_elements, get_strokes, list_arrows, list_formulas, list_grids, list_images, list_strokes, list_tags, list_texts, remove_arrow, remove_formula, remove_grid, remove_image, remove_text, reorder_elements, reorder_grids, reset_element_transforms, reshape_arrow, reshape_strokes, restore_stroke_widths, restyle_arrows, restyle_strokes, set_grid_origin, set_layer, set_paper, set_pinned, snap_points, tag_elements, transform_elements, transform_strokes, update_grid. Not the live-selection tools, not render_sketch, and nothing that creates, replaces or deletes a document.

A batch is ONE request: it has to finish within your client's timeout. An op that needs a device costs a round trip (roughly a tenth of a second), so keep a batch to a few hundred ops at most (limit 400). If the document changes while the batch runs — the user draws — the batch is run once more on the new document by itself; if it changes again, the batch's result is merged into the document as it then is and written, as long as the user and the batch did not change the same element. Only then — or when the document changes a third time — the answer is docChangedDuringOp with nothing written: send the batch again. A batch you cancel stops at its next op and writes nothing.

REPLY: one JSON object `{seq, results}` — `results` holds one entry per op, in order. A WRITE's entry is an object: `message` (its reply's first line), `seq`, and the fields its reply names — `id` for the element it made (always `id`, also for an arrow), `canvasBounds`, `ids`, `createdArrowIds` and so on, `notes` for anything it has to tell you. A read's entry is its listing. A batch whose ops changed nothing has `unchanged: true` and no `seq`. Rejected with docChangedDuringOp if the document changed while this call was being processed — re-read the document and retry. The USER CAN UNDO your edit at any time (one undo step per tool call), so ids you obtained earlier may no longer exist: re-read (list_strokes / list_texts / list_images / get_selection) before acting on them rather than caching. Subscribe to the resource infsketch://doc/<docId> if you want to be told when the document changes.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) every op works on. |
| `ops` | array | yes | The tool calls, in the order they are applied. |

Each item of `ops`:

| Field | Type | Required | Description |
|---|---|---|---|
| `tool` | string | yes | A tool name, e.g. add_arrow. |
| `arguments` | object | no | That tool's arguments, without docId. |

---

## Selection — reference

### `select_all`

Select every stroke, placed text, and placed image in the document on a connected device's live rect-select, replacing any existing selection — the agent equivalent of the user's Select All. REQUIRES a connected `controlSelection` device.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |

### `select_elements`

Select specific elements by id on a connected device's live rect-select, replacing any existing selection. Pass `strokeIds` (stroke ids, from `list_strokes`/`get_strokes`), `textIds`, and/or `imageIds` (text/image ids, from `get_selection` or the document summary), and/or `arrowIds` (from `list_arrows`), and/or `formulaIds` (from `list_formulas`; needs a device with the `formulas` capability) — at least one id across the arrays is required (enforced device-side). By default the selection rectangle is resized to hug the chosen elements; pass `keepRect: true` to leave the user's own marquee exactly where they dragged it. REQUIRES a connected `controlSelection` device.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |
| `arrowIds` | array | no | Arrow ids to select, from list_arrows or get_selection. |
| `formulaIds` | array | no | Formula ids to select, from list_formulas or get_selection. |
| `imageIds` | array | no | Placed-image ids to select. |
| `keepRect` | boolean | no | Keep the existing selection rectangle instead of resizing it to the chosen elements. Defaults to false. |
| `strokeIds` | array | no | Stroke ids to select. |
| `textIds` | array | no | Placed-text ids to select. |

### `clear_selection`

Clear the user's live rect-select selection on a connected device, returning it to idle — the agent equivalent of tapping outside the selection or hitting Escape. REQUIRES a connected `controlSelection` device.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |

### `get_selection`

Read the user's CURRENT live rect-select selection on a connected device. REQUIRES a connected device with the document open.

THE REPLY'S KEYS, because guessing them wastes a round trip and fails SILENTLY (absent JSON keys read as nothing, not as an error):

- `elements` — what is selected. NOT "strokes": each entry is   `{kind: "stroke"|"text"|"image"|"arrow"|"formula", id, canvasBounds, pinned}`,   so one list covers all five kinds (a formula's `canvasBounds` is its typeset box).
- `canvasBounds` — the union of the selected elements. NOT "bounds".
- `canvasRect` — the MARQUEE itself, which is a different thing: it is where the   user dragged, and it can be non-empty while `elements` is empty. NOT "rect".
- `canvasReferencePoint` — the pivot the user placed, absent if they have not.
- `active` — something is selected. `sessionActive` — select mode is ON. These   DIFFER: a user in select mode who has not swiped yet, or whose marquee   touched nothing, gives `sessionActive: true` with `active: false`.
- `uncommittedCopy` — a duplicate or paste that will be DELETED if you clear the   selection rather than committing it.
- `signature` — opaque; pass back as transform_selection's `expect`.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |

### `set_reference_point`

Place the reference point the user's live selection pivots/rotates/scales around, at the given CANVAS coordinates — the same point a manual rect-select drag drops. This does NOT snap to the grid; call `snap_points` first and pass one of its candidates if you want a lattice point. REQUIRES a connected `controlSelection` device with an active selection.

| Argument | Type | Required | Description |
|---|---|---|---|
| `canvasX` | number | yes | Canvas-space x. Not snapped. |
| `canvasY` | number | yes | Canvas-space y. Not snapped. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |

### `transform_selection`

Transform the user's live selection exactly as a manual rect-select transform would (one undoable step). `ops` is a list of 1 to 16 operations, composed left-to-right into one undo step (single fixed reference point): rotate {op:"rotate",degrees} (+ = clockwise, relative), scale {op:"scale",factor} (uniform), translate {op:"translate",dx,dy} (canvas points, no reference point), flipHorizontal / flipVertical. rotate/scale/flip pivot on the reference point the USER placed — if none is set the op fails (noReferencePoint); placing it yourself is not supported yet. Pass `expect` = a prior get_selection's `signature` to be rejected if the user changed the selection since (selectionChanged). Selected ARROWS scale their width with them only when their `keepsWidth` is false (list_arrows); otherwise points move and width, heads and dashes stay. REQUIRES a connected device with an active selection.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |
| `ops` | array | yes | 1 to 16 operations, composed left-to-right into one undo step. |
| `expect` | string | no | signature from get_selection. |

Each item of `ops`:

| Field | Type | Required | Description |
|---|---|---|---|
| `op` | string — `rotate`, `scale`, `translate`, `flipHorizontal`, `flipVertical` | yes | Which operation this entry is. |
| `degrees` | number | no | rotate: degrees about the reference point; positive = clockwise. |
| `dx` | number | no | translate: canvas points along x. |
| `dy` | number | no | translate: canvas points along y. |
| `factor` | number | no | scale: uniform factor about the reference point. |

### `preview_selection`

Preview a proposed transform of the user's live selection WITHOUT committing anything — the agent's scratchpad for a selection edit, the same role render_sketch's ephemeral strokes play for stroke authoring: synthesize → render → refine → only then commit via transform_selection. `ops` is 1 to 16 operations, composed left-to-right into one undo step (single fixed reference point), the same shape as transform_selection: rotate {op:"rotate",degrees} (+ = clockwise, relative), scale {op:"scale",factor} (uniform), translate {op:"translate",dx,dy}, flipHorizontal / flipVertical — pivoting on the reference point the USER placed (noReferencePoint if none is set). Returns a PNG plus metadata: canvas-space bounds for each transformed selected element (and, with includePoints, each stroke's transformed points), the overall selection bounds/referencePoint, and — per grid — the same line families render_sketch reports, so you can align the proposed transform before committing it. Arrows preview as they will commit: a scale keeps an arrow's width unless its `keepsWidth` is false. Selected formulas move too (`kind: "formula"`, their typeset box as bounds). `include`: "withContext" (default) renders the grid and the rest of the document's content behind the moved selection; "selectionOnly" renders just the transformed selection, transparent background, no grid pixels (grid metadata is still reported). `rect` bounds the render like render_sketch's; omit for auto-fit. Nothing here is ever written to the document or the live selection. REQUIRES a connected `controlSelection` device with an active selection.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |
| `ops` | array | yes | 1 to 16 operations, composed left-to-right into one undo step (single fixed reference point), same shape as transform_selection's ops. |
| `canvasRect` | array | no | [x, y, w, h] in canvas coordinates. Omit for auto-fit. |
| `duplicate` | boolean | no | Preview a stamp: render the originals plus a transformed copy together (requires ops). |
| `include` | string — `withContext`, `selectionOnly` | no | "withContext" (default): the grid plus the rest of the document's content behind the moved selection. "selectionOnly": just the transformed selection, transparent background, no grid pixels (grid metadata is still reported). |
| `includePoints` | boolean | no | Include each transformed stroke's canvas-space points alongside its bounds. Defaults to false. |

### `duplicate_selection`

Duplicate the user's live selection on a connected device. With no `ops`: a provisional copy in place — like the toolbar's duplicate, it commits on a later edit and is deleted on a later deselect. With `ops` (1 to 16, same shape as transform_selection's, composed left-to-right around the single reference point): clone + transform as one "stamp" undo step (a scale keeps an arrow's width unless its `keepsWidth` is false). Returns the new elements' keys/ids (formulas' as `createdFormulaIds`). Pass `expect` = a prior get_selection's `signature` to be rejected if the user changed the selection since (selectionChanged). REQUIRES a connected `controlSelection` device with an active selection.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |
| `expect` | string | no | signature from get_selection. |
| `ops` | array | no | 1 to 16 operations, composed left-to-right into one undo step (single fixed reference point), same shape as transform_selection's ops. Omit for a provisional in-place copy. |

### `draw_selection`

Draw strokes into the user's LIVE rect-select selection AND select them, in one step. `strokes` takes the same shape as draw_strokes. Composing draw_strokes + select_elements does the same thing but leaves a window where the stroke exists unselected; this is atomic. By default the user's selection rectangle is KEPT (you are drawing INTO it) — pass `keepRect: false` to shrink it to the new strokes. Stroke colours are light-canonical, same as draw_strokes — pass colorAppearance: "dark" if you picked them for the dark canvas. Requires an ACTIVE selection: noSelectionActive otherwise, userBusy mid-gesture. REQUIRES a connected `controlSelection` device.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |
| `strokes` | array | yes | Strokes to draw; same item shape as draw_strokes. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |
| `keepRect` | boolean | no | Keep the user's selection rectangle. Defaults to true. |

### `restyle_selection`

Restyle the strokes in the user's LIVE rect-select selection — `color` (#RRGGBB/#RRGGBBAA), a width, and/or `inkType` (pen/pencil/marker/monoline), exactly as the Properties panel does: `drawnWidth` makes every selected stroke draw that wide (the panel's Drawn), `toolWidth` re-inks each with the tool setting that draws that wide at nominal pressure, keeping its own pressure (the panel's Tool) — at most one of the two, both in canvas points. At least one field is required; an omitted field is left as each stroke has it. Unlike restyle_strokes (which edits document bytes and cannot refresh the canvas while a selection is open) this drives the app's own reink path, so the change appears immediately and lands as one undo step. `color` is light-canonical — pass colorAppearance: "dark" if you picked it for the dark canvas. noSelectionActive if nothing is selected; userBusy mid-gesture. REQUIRES a connected `controlSelection` device.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |
| `color` | string | no | #RRGGBB or #RRGGBBAA. Light-canonical (the light-appearance value); see colorAppearance. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |
| `drawnWidth` | number | no | How wide every selected stroke should DRAW at its widest, in canvas points — the Properties panel's Drawn width. |
| `inkType` | string — `pen`, `pencil`, `marker`, `monoline`, `fountainPen`, `watercolor`, `crayon` | no | pen, pencil, marker, or monoline. |
| `toolWidth` | number | no | The width of the tool setting to re-ink with, in canvas points: what it draws at nominal pressure — the Properties panel's Tool width. Each stroke keeps its own pressure. |

### `delete_selection`

Delete everything in the user's LIVE rect-select selection, exactly as the toolbar's Delete does — one undo step, canvas refreshed immediately. noSelectionActive if nothing is selected; userBusy mid-gesture. REQUIRES a connected `controlSelection` device.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name). |

---

## Reading the canvas — reference

### `render_sketch`

Renders a region of a document, specific strokes, and/or ephemeral candidate strokes that are not written to the document — use it to preview a stroke before committing it with draw_strokes, optionally composited over the document's real content to judge fit and alignment. Authored by a connected InfinitySketch device. Pass `appearance: "light"|"dark"` to render as though the device were showing that appearance, regardless of what it is actually showing — the default is the document's own (the last opener's device); two connected devices can be viewing in different modes, so render both to check your work in each. Returns a PNG plus metadata: the covered rect, the scale actually used, the appearance actually rendered, the canvas contentSize, and — per grid, only when the background draws grids (`paper+grid`, the default; list_grids reads them otherwise) — its id, thickness, and each drawn/snap line family's id, lineAngleDeg and label. These grid and family ids are what snap_points' gridIds and transform_strokes' snapTo refer to. Ephemeral `strokes`' `color` hexes are light-canonical like everywhere else on this surface — pass colorAppearance: "dark" if you picked them for the dark canvas. READ lineAngleDeg for a family's line direction, never infer it from `normal` — normal is PERPENDICULAR to the lines it describes ([1, 0] means VERTICAL lines, not horizontal). Only visible grids appear in the rendered image, but visible and enabled are independent — a grid can be snapped to without being drawable, or drawn without being snapped to; both flags are reported for every grid, so check `enabled` for whether a grid you can't see is still pulling strokes onto it. To ZOOM IN, shrink the rect: the scale rises to fill the pixel budget, up to 16x. (A 60x50pt rect comes back 960x800, not 120x100.) The scale actually used is always reported in the metadata. An empty document (nothing to auto-fit, no explicit rect) now renders at the document's saved viewport instead of failing — only an explicit include: "none" with no ephemeral strokes still fails with deviceFailed: emptyRender (there is deliberately nothing to show). REQUIRES a connected device — fails with noDeviceAvailable if none is connected, deviceTimeout if it doesn't respond in time, and deviceFailed: <reason> for a bad spec (e.g. an unknown strokeKey). Read-only: it never writes to the document, so there is no seq assigned and nothing to retry.

REPLY: a PNG image plus a metadata text block. With writeToFile: true there is NO image — the reply is one JSON object of that same metadata plus `filePath` (an absolute path on the machine the server runs on) and `renderUrl` (a path RELATIVE to this server, e.g. /api/renders/<name>.png — join it to the address you reached this server on and download it, which is what to do when you are NOT on the server's machine). The metadata's `renderedBy` names the kind of device that made the image ("mac", "ipad", "iphone"). A text in the SYSTEM font (list_texts: `family: "System"` — every text made before the app had its own font) is set differently on a Mac: 4 to 5 % wider below 20 pt and with another line height, so a wrapped line can break at another word; an iPad and an iPhone set it alike. A text in Inter (the default of a new text) or another named family, and a formula, are the same on every device. So compare an image of system-font text only with one from the same kind, or ask for one with `device`.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to render. |
| `appearance` | string — `light`, `dark` | no | Which appearance to render. Default: the document's own (the last opener's device). Two connected devices can be viewing in different modes — render both to check your work in each. |
| `arrowFields` | array | no | Narrows each entry of the metadata's `arrows` and `restyledArrows`, as `fields` narrows a listing: `index` / `id` and `canvasBounds` always stay, and of the `style` only the fields named here (`"style"` keeps all of it). `[]` gives the boxes alone — a dozen candidates cost 12 kB with their styles. Omitted: everything. |
| `arrowIds` | array | no | With include: "arrows", the arrow ids (list_arrows) to show. |
| `arrows` | array | no | EPHEMERAL candidate arrows to render over the document — never written. Each takes EXACTLY add_arrow's fields (canvasPoints, preset, every style field, layer) and is built by the same code, so the preview is what add_arrow would place; omitted fields take the user's new-arrow style. Iterate: render → adjust → render → add_arrow. The reply's metadata `arrows` reports each one's `canvasBounds` and the `style` it resolved to (preset + overrides, clamps included) — `arrowFields` leaves the style out. |
| `axes` | boolean | no | Overlay light tick marks and coordinate labels along the edges. Defaults to false (a render meant for visual judgement stays clean). |
| `background` | string — `transparent`, `paper`, `paper+grid` | no | "transparent", "paper" (the document's background colour for the current appearance), or "paper+grid" (default — the grid is what agents align to). |
| `canvasRect` | array | no | [x, y, w, h] in canvas coordinates. Omit for auto-fit: the tight bounding box of everything rendered, expanded by padding. |
| `colorAppearance` | string — `light`, `dark` | no | The appearance this call's colour hexes were authored in. Default "light" — the canonical space every colour on this surface speaks. Pass "dark" when you picked colours for how they look on the DARK canvas; the device converts them to the stored light-canonical form. |
| `device` | string — `mac`, `ipad`, `iphone` | no | Render on a device of this kind, or fail with noDeviceAvailable when none is connected. Omitted, the server picks (a device that has the document open is preferred). Devices lay text out a little differently, so an image that must not change from one export to the next — one meant for publishing — should always name the same kind. list_open_docs shows the kinds connected. |
| `fitTags` | array | no | Fit the picture to the elements carrying ANY of these tags (plus padding) instead of to everything — so a stray pen dot far from the sheet does not set its size. Everything inside the area is still drawn. Ignored when canvasRect is given. |
| `formulaIds` | array | no | With include: "formulas" (which requires it), the formula ids (list_formulas) to show. |
| `include` | string — `document`, `strokes`, `arrows`, `formulas`, `none` | no | What document content to render, alongside any ephemeral strokes and arrows below. "document" (default): every stroke, placed image, text, arrow and formula. "strokes": only the strokes named by strokeIds — no images or texts. "arrows": only the arrows named by arrowIds (and restyle.arrowIds) — a clean swatch. "formulas": only the formulas named by formulaIds (needs a device with the `formulas` capability). "none": nothing from the document. |
| `maxPixels` | number | no | Pixel budget. Defaults to 1000000, hard ceiling 4000000. An over-large request — a larger budget, or a `scale` whose image would pass the ceiling — is downscaled to the ceiling, not rejected: the metadata reports the `scale` actually used, and `requestedScale` when an explicit scale was reduced. |
| `padding` | number | no | Auto-fit margin in canvas points. Defaults to 10% of the fitted box's larger side, minimum 20. |
| `restyle` | object | no | Render EXISTING arrows as if restyled — the document unchanged: `arrowIds` plus any of restyle_arrows' fields (preset, heads, widths, dash, color, opacity, keepsWidth …), applied by the same code restyle_arrows uses. Iterate: render → adjust → render → restyle_arrows. The metadata's `restyledArrows` reports each one's `canvasBounds` and resolved `style`. Combine with include: "arrows" for an isolated swatch. |
| `scale` | number | no | Pixels per canvas point, at most 16. THIS is the knob for how big the image comes back — and by default the image is returned INLINE, so its size is a cost you pay on every call (with writeToFile: true it is not, so a big scale is cheap there). Omit it and the renderer picks a scale that fits `maxPixels`. |
| `strokeIds` | array | no | With include: "strokes", the stroke ids (as returned by list_strokes) to show. |
| `strokes` | array | no | EPHEMERAL candidate strokes to render — the exact stroke shape draw_strokes takes. Synthesized through the same code a commit would use, so the preview has the same geometry and style draw_strokes would commit, but nothing here is ever written to the document. |
| `writeToFile` | boolean | no | Write the PNG to a file on the machine the server runs on and return its absolute path as `filePath`, INSTEAD of returning the image inline. Defaults to false. Use it when you want the pixels for something other than looking at them — compositing, diffing, handing to another program — or when you want a large render without paying for it in context: a file costs nothing to receive, so `scale` can go to 16 without the size penalty an inline image carries. The server names the file (there is deliberately no output-path argument) and keeps the directory bounded, evicting the oldest renders — so treat the path as scratch and read it soon, not as somewhere to archive anything. If you are not on the server's machine, use the reply's `renderUrl` instead of `filePath`: the same render is downloadable from this server, and an evicted one is a plain 404. |

Each item of `strokes`:

| Field | Type | Required | Description |
|---|---|---|---|
| `canvasPoints` | array | yes | The stroke's polyline; at least 2 points. Each point is either an [x, y] pair or a rich point object. |
| `color` | string | no | Stroke colour as #RRGGBB or #RRGGBBAA hex. OMIT IT to inherit the colour of the tool the user currently has selected in the picker (see get_tool); falls back to a paper-contrasting default when no inking tool is selected. Light-canonical (the light-appearance value); see colorAppearance. |
| `drawnWidth` | number | no | How wide the stroke DRAWS, in canvas points — the ink you see, the Properties panel's Drawn width; 5 matches a 5 pt grid. Not scaled by a later transform (canvasInkBounds shows the extent on screen). OMIT IT to inherit the width of the tool the user currently has selected (see get_tool's toolWidth). |
| `inkType` | string — `pen`, `pencil`, `marker`, `monoline`, `fountainPen`, `watercolor`, `crayon` | no | The ink to draw with. OMIT IT to inherit the ink the user currently has selected (see get_tool); pen when no inking tool is selected. THEY DIFFER IN CHARACTER, not only in name, and you cannot see that from a listing: `pen` is opaque and even — reach for it for solid fills, flat colour, and anything you layer; `marker` is wide and TRANSLUCENT, so colours build where strokes overlap and whatever is underneath shows through (painting a solid area in marker leaves the paper visible between passes); `pencil` is textured; `fountainPen`, `watercolor` and `crayon` are expressive — try them and look. Each ink has a thinnest width it can draw (below it a stroke is effectively INVISIBLE), so a drawnWidth under it is raised and the reply says so. A pen whose width is CONSTANT is a monoline, and lists as one — including every pen you author with a single `drawnWidth`. Monoline is not a different rendered ink but a tool behaviour ("hold the width constant whatever the pressure"), PencilKit's archive records it as pen, and the app derives the name back from the uniform sizes, so `pen` with one width and `monoline` are the same stroke and read back as `monoline`. A pen reads back as `pen` only when its per-point `stampSize` varies. |
| `smooth` | boolean | no | How to read `points`. DEFAULT false: they are a POLYLINE — straight segments, sharp corners, which is almost certainly what you mean. Set true to have them treated as spline knots and smoothly interpolated (useful for a curve given as a few sparse points) — PKStrokePath splines THROUGH its control points, so a sparse polyline misread as knots renders as a rounded teardrop, not the shape you asked for. Note reshape_strokes defaults the OTHER way. A polyline too corner-dense to fit the 4000-point canonical budget fails loudly — send fewer points, or split the shape into several strokes. smooth: true is NOT the escape from that: it skips the budget (the verbatim path has no point cap of its own, only the message-size limit) precisely BECAUSE it does no corner work at all, so every sharp corner then comes out rounded. |

### `export_sketch`

Renders a document for PUBLISHING and writes it to a file — a PNG, or with `format: "pdf"` a PDF page: the paper without the grid, in the appearance you name, the content with a narrow margin. It is render_sketch with the defaults a posted image needs, so none of them can be forgotten — render_sketch is for looking and aligning (the grid is on, the appearance is whatever device opened the document last, the image is small). Read-only. The image may be up to 16 megapixels, four times render_sketch's ceiling, because it goes to a file and never into the reply; without `scale` or `maxPixels` it is about 8 megapixels. `appearance` is REQUIRED: an export must not depend on who opened the document last. A text in the system font is laid out differently on a Mac than on an iPad or iPhone (render_sketch's description), so name `device` when exports must match from one day to the next. REQUIRES a connected device with the `exportRender` capability. REPLY: ONE JSON object — the render's metadata (`canvasRect`, `pixelSize`, `scale`, `appearance`, `renderedBy`, …) with `filePath` (absolute, on the server's machine) and `renderUrl` (relative to this server; download it when you are not on that machine). The server names the file and keeps its render directory bounded, oldest first: copy the file soon. PDF (`format: "pdf"`, needs a device with `exportPdf`): ONE page of the same area in canvas points, on which texts are text (selectable, sharp at any zoom), arrows, shapes and formulas are vectors, and the strokes are one picture placed between the back and the front objects — ink has no vector form. `scale` is then the pixels per canvas point of that picture and of placed photos (default 4, from 0.25 to 16; lowered for a very large or very long sheet, the metadata's `strokeScale` says what was used) and `maxPixels` is not taken. With `canvasRect` the page holds only what reaches into that part. the metadata is `format`, `canvasRect`, `pageSize` (PDF points; an area longer than 14400 is scaled down to it), `strokeScale`, `appearance`, `paperColor`, `renderedBy`.

| Argument | Type | Required | Description |
|---|---|---|---|
| `appearance` | string — `light`, `dark` | yes | Which appearance to export: the light page or the dark one. Required. |
| `docId` | string | yes | The document (its id, or its name when no other document has that name) to export. |
| `background` | string — `paper`, `transparent` | no | "paper" (default): the document's paper color for `appearance`. "transparent": no paper. The grid is never exported — use render_sketch with "paper+grid" to see it. |
| `canvasRect` | array | no | [x, y, width, height] in canvas points: exactly this part. Omitted: everything in the document, with `padding` round it. |
| `device` | string — `mac`, `ipad`, `iphone` | no | Export on a device of this kind, or fail with noDeviceAvailable when none is connected. Omitted, the server picks. |
| `fitTags` | array | no | Fit the picture to the elements carrying ANY of these tags (plus padding) instead of to everything — so a stray pen dot far from the sheet does not set its size. Everything inside the area is still drawn. Ignored when canvasRect is given. |
| `format` | string — `png`, `pdf` | no | "png" (default): a picture. "pdf": one page with texts, arrows, shapes and formulas as vectors and the strokes as a picture. |
| `maxPixels` | number | no | Pixel budget when `scale` is omitted. Default 8000000, at most 16000000. Not taken for a PDF. |
| `padding` | number | no | The margin round the content when `canvasRect` is omitted, in canvas points. Default 40. |
| `scale` | number | no | Pixels per canvas point, at most 16. Reduced when the image would pass 16 megapixels or 8192 pixels on a side; the metadata then names `requestedScale`. Omitted: the scale that fits `maxPixels`. For a PDF: the strokes' and photos' pixels per canvas point, 0.25 to 16, default 4. |

### `get_tool`

Report the tool picker's CURRENT tool on the connected device — `isInkingTool`, and when true `inkType`, `toolWidth`, `pickerDialWidth` and `color` (#RRGGBBAA). READ THIS BEFORE DRAWING and pass the values explicitly to draw_strokes / draw_selection / render_sketch, so strokes you author match the pen the user is holding unless they asked for something else. The values are never applied implicitly: you hold them, so a preview and its commit are the same numbers even if the user switches tools in between. `isInkingTool` is false for the eraser, lasso, or Bring to Front — nothing sensible to inherit, so use your own values. `color` is reported LIGHT-CANONICAL, whatever appearance the device is currently showing — copy it into draw_strokes/restyle_strokes verbatim, no colorAppearance needed.

`toolWidth` is how wide this tool DRAWS at nominal pressure, in canvas points — the Properties panel's Tool width — so it is what to pass as draw_strokes' drawnWidth to match the user's pen (an omitted drawnWidth inherits it for you), and restyle_strokes' toolWidth takes the same unit. `pickerDialWidth` is the picker's raw dial, PencilKit's own number, reported for completeness; no tool takes it. Needs no selection. REQUIRES a connected `controlSelection` device.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | Any open document id on the device. |

### `diff_docs`

What differs between a document and a BASE copy of it, element by element — read-only. THE way to learn what the user changed: keep a copy when you finish (the bytes of the `infsketch://doc/<id>/raw` resource, saved to a file, or a second document), and when the user says "I adjusted it", diff against that copy before you touch anything, so their changes are taken over and not overwritten.

It compares CONTENT, not bytes: a device that merely opens a document rewrites its thumbnail, viewport and appearance, and re-archives its strokes, so the raw bytes change when nobody edited anything. `equal: true` means the sync engine sees no change. Give exactly one base: `baseDocId` (another document on this server) or `basePath` (an ABSOLUTE path to a saved .infsketch copy on the machine the server runs on). REQUIRES a device with the `diffDocs` capability; baseNotFound for an unknown `baseDocId`, baseUndecodable when the base is not a document.

REPLY: one JSON object `{equal, bytesEqual, added, removed, changed, changes, retagged, reordered, docFields}`. `added`, `removed` and `changed` are each `{strokeIds, textIds, imageIds, arrowIds, formulaIds}` (every key present) — ids of this document for added and changed, of the base for removed. `changes` maps each changed id to what differs: "geometry" (where it is, its transform, an arrow's points, a wrap width), "content" (a text's characters, a formula's source, an image's pixels), "style" (everything else). `retagged` lists elements whose tags differ, `reordered` is true when the stacking of what both have differs, and `docFields` names the document's own fields that differ (grids, paper, export settings). With `details: true` also `details: {changed, removed, added}`: for each changed id `{field: {before, after}}` of the fields that differ (canvasBounds, text, spans, fontSize, color, latex, an arrow's nodes and style keys, tags …), and for each removed or added id what that element is (kind, canvasBounds, text or latex, tags and style) — a removed id no longer resolves in the document, so this is the only place to read it.

| Argument | Type | Required | Description |
|---|---|---|---|
| `docId` | string | yes | The document as it is now (its id, or its name when no other document has that name). |
| `baseDocId` | string | no | The base: another document on this server (id, or unambiguous name). |
| `basePath` | string | no | The base: an absolute path to a .infsketch file on the machine the server runs on. |
| `details` | boolean | no | true: also the values — before and after for each changed field, and what each removed or added element is. |

