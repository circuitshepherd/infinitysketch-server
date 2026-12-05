import Foundation

/// The `infsketch://guide` resource: the cross-cutting things an agent needs to know that do not
/// belong to any one tool.
///
/// **WHY THIS EXISTS.** Everything learned the hard way about this surface was being written into
/// the repository's `CLAUDE.md` — which is read by agents working on the CODEBASE and never by an
/// agent driving the MCP API. The knowledge was in the wrong place for the people who need it.
/// Per-tool traps belong in that tool's own description and are there; this covers what spans
/// tools, or what you need before you have picked one.
///
/// Every claim below was MEASURED against a live device while doing real work — building a chart,
/// laying out a floor plan, drawing two finished pictures — not inferred from the source. Where a
/// number appears, it came from an experiment.
///
/// Keep it SHORT. It is read in full, every time, by something with a budget. New entries earn
/// their place by having cost someone an hour; a fact that fits in one tool's description belongs
/// there instead.
enum AgentGuide {
    static let markdown = """
    # InfinitySketch: what to know before you draw

    You are editing a real document that a person may have open in front of you. Everything here \
    was measured while doing actual work, not inferred.

    ## Start here

    - **`list_docs`** — what exists. `open: true` means a device has it on screen, so your writes \
      land live on the user's canvas while they watch.
    - **A document is its id; its name is a label.** Every tool takes the id or, when no other \
      document has that name, the name. Two documents may share a name — then a name is refused \
      `ambiguousName` with the ids to choose from. `list_docs` gives both. `create_doc(name)` \
      returns the new id.
    - **`render_sketch`** — look at it. Your most useful tool by a distance: propose, render, \
      check, adjust. Its metadata carries the paper colour, every grid, and the viewport. \
      **`scale` is pixels per canvas point, and the image comes back INLINE — so its size is a \
      cost you pay on every call.** 0.5 to check a layout, higher only to inspect detail.
    - **`undo_last_edit`** — take back your own last write, on any document. Only your writes are \
      recorded, never the user's, so it can never reverse their work.
    - **Drawing needs a device that is running.** Strokes, renders and most writes are made by a \
      connected app, and a phone or tablet stops when its screen locks. While you call tools the \
      server keeps its own machine awake and asks the connected devices to keep their screens \
      on, until ten minutes after your last call. A call that finds no device waits 15 seconds \
      for one (a minute when the last device left moments ago) before it fails \
      `noDeviceAvailable`, and the error says which kind of device left and how long ago: ask \
      the person to unlock a phone or tablet — it reconnects within seconds — and call again. \
      A call whose device leaves before it answers is sent once more, by the server, to the \
      device that comes back within that minute: nothing was written by the first try.

    ## Where to put things

    The canvas is 40 000 × 40 000 points and the user is looking at a small window of it, usually \
    nowhere near the origin. **Drawing at (100, 100) because it seems reasonable puts your work \
    tens of thousands of points off-screen.**

    `render_sketch`'s metadata reports `viewport.canvasVisibleRect` — the canvas rect the user can \
    actually see, with the toolbar and tool picker already subtracted. Compose inside it. It is \
    absent when nobody has the document open, which is the honest answer rather than a guess.

    Sizing matters as much as position: a phone shows roughly 440 × 810 points. A layout built for \
    an imagined 800-point width arrives cropped, and you will not find that out from any reply.

    **If the grid is visible, ANCHOR TO IT — the visible rect is not a grid reference.** Its origin \
    comes from the toolbar's height, so it has an arbitrary phase against the lattice: on one \
    device that y was 20142, two points off a 20-point grid, and a technical drawing laid out from \
    it sat two points off every line. Round the rect onto the lattice first \
    (`ceil(y / spacing) * spacing`), then work in multiples of the spacing inside it. \
    `render_sketch`'s grid metadata gives you `drawSpacing` and `phase` for exactly this.

    ## Coordinates: every field name tells you its space

    **`canvas*` is CANVAS SPACE — what the user sees**, transform applied, the space you can \
    point at. A point's **`stampSize`** is a stroke's raw per-point ink size (PencilKit's own), \
    which a transform does NOT scale.

    So `canvasPoints`, `canvasInkBounds`, `canvasPathBounds`, `canvasRect`, `canvasTranslate`, \
    `canvasX`/`canvasY` — against a point's `stampSize`. Inside a `canvasPoints` array the points \
    are plain `x`/`y`: the container already declared the space.

    `get_strokes` returns points with the transform ALREADY applied and \
    `reshape_strokes` inverts it for you, so a fetch → alter → put-back needs no matrix work. The \
    `localToCanvasTransform` array is informational — never something you apply yourself.

    ## Widths: Drawn and Tool, the Properties panel's own

    Every stroke width you read or set is in canvas points, in the two quantities the user's \
    Properties panel shows, so "make it 5 pt" means the same to you and to the user:

    - **`drawnWidth`** — how wide the stroke DRAWS at its widest, pressure and all: the ink you \
      see (5 matches a 5 pt grid). `draw_strokes` and `fill_region` take it; `restyle_*` sets it.
    - **`toolWidth`** — how wide the stroke's TOOL SETTING draws at nominal pressure: what the \
      user's palette dot or Tool field says. Setting it re-inks a stroke as if drawn with that \
      setting, keeping its own pressure. `get_tool` reports the user's current one.

    They are equal for anything drawn at even pressure — every stroke you author — as long as the \
    tool's dial can reach that width (a Tool width is only ever one the dial can set). They differ \
    for a user's pressure-drawn stroke: drawn lightly, a pen at Tool 4 may be Drawn 3.

    Neither is scaled by a transform the stroke carries (a stroke scaled up by 3 draws three \
    times wider than its drawnWidth): the widths are what `restyle_strokes` sets, so reading one \
    and writing it back leaves the stroke as it was. **Use `canvasInkBounds` for true on-screen \
    extent**, or `restore_stroke_widths` to take the scale off the ink.

    ## Points, and the one asymmetry that will bite you

    `draw_strokes` reads your points as a POLYLINE: corners come out sharp, which is what a point \
    list usually means. `reshape_strokes` reads the same list VERBATIM, as spline knots, because a \
    reshape may be handing back a curve a human drew and re-sampling would flatten it.

    So the identical array means different things in the two tools. Send a rectangle to `reshape` \
    the way you sent it to `draw` and it comes back a rounded blob. Pass `smooth: false` to \
    reshape as a polyline. The reply tells you when corners were rounded — read it.

    ## Ink

    The inks differ in character, not just name, and you cannot see that from a listing:

    - **`monoline`** — opaque, uniform. The one for solid fills, flat colour, anything layered. \
      A pen whose width is constant IS a monoline and lists as one — every pen you author \
      with a single `drawnWidth` reads back as `monoline`, the name the user's Layers panel \
      shows for it too.
    - **`marker`** — wide and TRANSLUCENT. Colours build where strokes overlap and whatever is \
      underneath shows through. Painting a solid area with it leaves the paper visible.
    - **`pen`** — tapers with force; the everyday line.
    - **`pencil`** — textured.

    Each ink has a thinnest width it can draw (below it a stroke is effectively invisible) and a \
    widest; a `drawnWidth` outside that is drawn at the nearest end and the reply says so.

    **Use `fill_region` for a solid area** — one call, and the device generates the passes. Do not \
    hand-roll scanlines: that is what it replaces. Concave shapes fill correctly, `spacingRatio` \
    above 1 turns it into hatching, and the reply tells you how many strokes it cost. Two honest \
    limits: the document still carries them all, and a fill does not follow its outline if you \
    reshape the boundary afterwards.

    ## Colour, and dark mode

    Every colour hex on this surface is **light-canonical** — the LIGHT-appearance value, \
    which is what PencilKit stores. A dark canvas renders its CONVERSION: black and white \
    swap, greys flip, saturated hues barely move. So on a dark document, what you pass is \
    not what you see — pass `colorAppearance: "dark"` instead of reverse-engineering \
    inverted hexes; the device converts for you. The stroke tools report what was stored \
    (`storedColors` / `storedColor`); the text and selection tools convert silently, so \
    `list_strokes` or a render is how you confirm.

    Three regimes, all named: strokes and text colours adapt (light-canonical wire); \
    **grid colours are literal** (one value, both modes); **paper is an explicit pair** \
    (`set_paper` light/dark). The document's `darkColorScheme` is only the LAST OPENER's \
    device appearance — two connected devices can be viewing the same document in \
    different modes at once. `render_sketch` takes `appearance: "light"|"dark"`: check \
    your work in both, and verify colour behaviour with GREYS, where conversion actually \
    moves.

    ## Images

    **`add_image` takes a `path`, not the image data.** The path is a file on the machine THIS \
    SERVER runs on, and the server reads it — so no image bytes pass through your context. Write \
    a generated image to a file and pass its path; there is deliberately no way to inline it, \
    because that is what a base64 argument used to invite and it corrupted images in transcription. \
    Omitting `canvasWidth`/`canvasHeight` places at the image's NATURAL PIXEL SIZE, which for a \
    photo is thousands of points across; the reply names the bounds it actually occupied and the \
    source's pixel size, so size it from that rather than from a render.

    ## Layers

    **Texts, images, arrows and formulas are placed OBJECTS, in two layers.** A document paints, \
    bottom to top: pinned images, BACK objects, the grid, the strokes, FRONT objects. A text, an \
    arrow or a formula is `front` unless you say otherwise, an image `back`: `layer` on \
    `add_text` / `add_image` / `add_arrow` / `add_formula` sets it, `set_layer` moves existing \
    ones, and the `list_` tools report it. Within a layer the kinds share ONE order — `reorder_elements` \
    puts an object above (or below) everything in its layer, whatever its kind. So a caption that \
    must sit behind the user's ink goes in `back`, and a callout over it stays `front`. Setting a \
    layer needs an app with the `objectLayerWrites` capability; an older app is never asked.

    ## Arrows

    **An arrow is its own element, not a stroke** — what the app's Arrow tool draws: a line \
    through its NODES, a shape at each end (`startHead`, `endHead`), a `drawnWidth` in canvas \
    points and a light-canonical `color`. Two `canvasPoints` make a straight arrow, more make \
    sharp corners (an L or Z connector); `nodes` instead give each point a type — `corner` \
    or `smooth` (the curve passes through it smoothly, an S-curve from a few points; Edit arc \
    writes these). An arrow takes at most 4000 points or nodes: thin a plotted curve first, \
    keeping its turning points. Place \
    one with `add_arrow`, read them with `list_arrows` (`nodes`, and `canvasBounds` of the curve \
    as drawn), change one's shape with `reshape_arrow` (same id, style and order — read the \
    nodes, edit, send back), restyle with `restyle_arrows`, delete with `remove_arrow` \
    (server-side, works on a closed document). **What you omit is the user's new-arrow style** \
    (what their Arrow tool draws now), and `preset` names one of the user's presets \
    (`list_arrow_presets`) — a headless preset like "Line" makes the arrow a plain line; a preset \
    holds no color, so the arrow keeps the color it has or would get. \
    **It has no transform**: moving, turning or \
    scaling one (`transform_elements`' `arrowIds`, or a live selection) rewrites its points, and \
    its heads never skew. **A scale keeps its width** while `keepsWidth` is true (the default, \
    also of the built-in presets); with it false the width, heads and dashes scale too and \
    `restore_stroke_widths` takes it back (`list_arrows`' `unscaledWidth`; the user's Unscale \
    button does the same). **A dashed line's pattern is laid by `dashAlignment`**: `fitGaps` \
    (default — dashes exact, gaps adjusted, ends as `dashEndsOn`), `fitPattern` or `exact` (from \
    `dashAnchor`), shifted by `dashOffset` (widths); with the fit modes `dashCorners` (default true) \
    fits each run between corners on its own, a dash centered on every corner. **Corners turn round by default**: each interior corner point has its own `join` \
    (`round`, `miter` — sharp, cut to a bevel past its `miterLimit` in half widths — or `bevel`) in \
    `nodes`, and `cornerJoin` / `cornerMiterLimit` on add / restyle set every corner at once. \
    **The user's presets and new-arrow style are writable**: `save_arrow_preset`, \
    `rename_arrow_preset`, `delete_arrow_preset`, `move_arrow_preset`, `restore_arrow_presets`, \
    and `get_new_arrow_style` / `set_new_arrow_style` — device settings, not document edits, \
    so they write no document and have no undo. **Preview before committing**: \
    `render_sketch` takes ephemeral `arrows` (add_arrow's fields) and `restyle` (restyle_arrows' \
    fields with `arrowIds`), drawn by the commit's own code so the picture is what the commit \
    will draw; `include: "arrows"` with `arrowIds` renders only those arrows, a clean swatch. `arrowIds` also work in `select_elements`, `copy_elements` and \
    `reorder_elements`, and its id in `tag_elements` and `set_pinned`. Its ends and middle are \
    `snap_points` candidates with `objects: true`. These need a device with the `arrows` \
    capability — an older app has none and is never asked.

    ## Formulas

    **Mathematics has two forms; pick by what it sits in.** A formula ON ITS OWN — an equation, \
    a labeled quantity beside a diagram — is a formula object: `add_formula` with ONE LaTeX \
    formula WITHOUT `$` markers (`E = mc^2`, `\\frac{a}{b}`), at `canvasX`/`canvasY` = the LEFT END \
    OF ITS BASELINE, typeset at `fontSize` points. Mathematics INSIDE A SENTENCE is a text \
    with `inlineMath: true` (`add_text`), each formula between `$` signs — set so that its \
    letters have the x-height of the words around it (in Inter 1.235 times the font size up to \
    14 pt, 1.167 times from 32 pt), \
    so a formula in a line needs NO size of its own; a span's `fontSize` on a `$…$` part is the \
    size of the words it is matched to, not of the mathematics. **A source that does \
    not typeset is stored, not refused**: `typeset: false` and the parser's `message` come back, \
    the app shows the source as plain text, and you correct it with `edit_formula` — which keeps \
    the formula's anchor in place, so a changed source never jumps. The anchor is the baseline's \
    left end unless `anchor` picks another point of the box (`{row: "baseline", column: \
    "center"}` keeps a centered formula centered). `list_formulas` reports \
    each one's `canvasBounds`, `canvasBaseline` and `canvasAxis` (the left end of the math axis, where a \
    fraction's bar lies: set a bar or a second formula beside it there) as measured by the device; `remove_formula` works on a closed \
    document. Move, copy, reorder and select formulas with the element and selection tools' \
    `formulaIds`, and their ids work in `set_layer`, `set_pinned` and `tag_elements`. The color \
    is light-canonical, as everywhere. These need a device with the `formulas` capability — an \
    older app has none and is never asked.

    ## Working alongside a person

    - **Tag what you may need again.** `tag_elements`, or `tags` at creation. Tags live in the \
      document, so they outlast this task and this session — `find_elements` resolves them later, \
      and `list_tags` says what a document already holds. A tag covers a SET, so tag the whole \
      roof, not just one stroke of it. Without one you cannot find your own axis again and will \
      redraw the chart, taking the user's annotations with it. **Grids carry tags too, but \
      `find_elements` never returns one** — set them with `add_grid`/`update_grid`, read them from \
      `list_grids`, and watch the `grids` count in `list_tags`: a tag with a grid in it has a \
      lattice that resolving the tag will not hand you.
    - **Edit in place; never rebuild.** `reshape_strokes`, `restyle_strokes`, `transform_elements` \
      keep an element's identity and its history. Deleting and redrawing loses both.
    - **Snap candidates are ranked by DISTANCE, not by suitability.** `snap_points` returns every \
      plausible answer including from invisible and disabled grids. On the factory document the \
      three nearest candidates to a point all belong to an invisible 1 pt grid — "snap to where \
      you already are" — while the visible 20 pt intersection you actually want sorts LAST. \
      Reading `candidates[0]` puts your work between the drawn lines.
    - **The user can undo you** — one step per tool call — so an id you obtained earlier may be \
      gone. Re-read rather than caching.
    - **Many elements, one edit: `batch`.** A chart or a circuit is dozens of tool calls; sent \
      one by one each is its own undo step for the user and its own change on the canvas they \
      are watching. `batch` runs them on one working copy and writes once — all or nothing.
    - **A write answers twice: a text, and the same as `structuredContent`.** The text differs \
      from tool to tool; the object has one shape — `message`, `seq`, `id` for the element made \
      or touched (always `id`), and whatever else the reply names (`canvasBounds`, `ids`, \
      `createdArrowIds`, `notes`) — and `device`, the kind of device (mac, ipad, iphone) that did \
      the work. A script should read the object.
    - **Bytes are not content.** A device that only opens a document rewrites its thumbnail, \
      viewport and appearance, so the raw bytes change when nobody edited anything. To learn \
      whether — and what — a user changed, keep a copy when you finish and call `diff_docs` \
      against it.
    - **A shape that stacks with lines is an object, not a fill.** `add_shape` places a \
      rectangle, an ellipse, a circle, a polygon or a solid dot as ONE arrow object with a closed \
      path (`filled: true` paints the inside — in the line's color, or in `fillColor`, so a \
      white box with a black border is one object); `add_arrow` takes `closed` and `filled` for any \
      outline. It lies among the arrows, texts and formulas, so a face can cover a line. \
      `fill_region` and `draw_dots` make STROKES, which always lie below every object — right \
      for hatching and for marks the user edits like their own pen strokes.
    - **The system font is not the same on every device.** A new text is in Inter, the font \
      the app bundles (`Inter Variable`), and is laid out the same everywhere; so is any other \
      named family, and a formula. A text in the SYSTEM font — `list_texts` says \
      `family: "System"`; every text made before the app had its own font is one — is set 4 \
      to 5 % wider on a Mac than on an iPad or iPhone below 20 pt, and its lines are spaced \
      differently, so a wrapped caption can break at another word and an export depends on \
      which device rendered it (`renderedBy`). Give such a text a `family` if it must not move.
    - **Errors carry the answer.** `unknownDoc` lists the documents that exist; \
      `noSelectionActive` names what IS open; `deviceTimeout` and `deviceDisconnected` say \
      whether the call can have changed anything. Read the whole message before retrying.
    """
}
