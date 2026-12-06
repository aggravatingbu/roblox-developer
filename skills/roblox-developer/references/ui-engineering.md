# UI engineering

How to build interface that holds on every screen. What it should look like is in `hud-design.md`.

## Containers

- A `ScreenGui` per layer (HUD, menu, overlay/modal, debug), ordered with `DisplayOrder`. Toggle whole
  layers with `Enabled`.
- Set explicitly on creation: `ResetOnSpawn = false` (default is true and wipes UI state on every death),
  `ZIndexBehavior = Sibling` (a ScreenGui from `Instance.new` defaults to Global), `IgnoreGuiInset` or
  `ScreenInsets`.
- `ScreenInsets`: `CoreUISafeInsets` (default; clear of the top bar and notches, right for interactive
  UI), `DeviceSafeInsets` (clear of notches only), `TopbarSafeInsets`, `None` (full bleed; backgrounds and
  vignettes only).
- UI code is client code. The server never builds or reads a player's UI; it sends data.
- World-space UI: `BillboardGui` (faces camera, set `MaxDistance`) and `SurfaceGui` (on a part; for
  interactive ones parent to `PlayerGui` with `Adornee`).

## Layout

- `UDim2` = scale (fraction of parent) + offset (pixels). `AnchorPoint` picks which point of the object
  sits at `Position`; anchor HUD blocks to the screen edge or corner they belong to
  (`AnchorPoint = (1, 1)`, `Position = UDim2.new(1, -24, 1, -24)` for bottom-right).
- Pick **one** scaling strategy per screen and say which:
  1. *Reference resolution + `UIScale`*: lay out in pixels for one size (say 1440x900), put a `UIScale` on
     the root and set `Scale = math.min(viewport.X / refX, viewport.Y / refY)`, clamped, updated when
     `Camera.ViewportSize` changes. Edge-anchored blocks keep their corner. Best for HUDs.
  2. *Scale + constraints*: sizes in scale with `UIAspectRatioConstraint`, `UISizeConstraint` and
     `UITextSizeConstraint` to keep shapes and limits. Best for full-screen menus.
  Mixing raw pixel offsets with unconstrained scale is how layouts fall apart at 4:3 and ultrawide.
- Let the engine lay out lists: `UIListLayout` (with flex via `UIFlexItem`), `UIGridLayout`, `UIPadding`,
  `AutomaticSize`. Set `LayoutOrder`; do not compute positions by hand for things that are a list.
- `AbsolutePosition`/`AbsoluteSize` are valid only after layout: read them in a deferred callback or on
  their changed signal, not right after parenting.
- `GuiService.ViewportDisplaySize` (Small / Medium / Large) is the supported way to choose a compact or
  roomy layout; do not infer device from pixel counts.
- Rounded corners `UICorner`; outlines `UIStroke` (not `BorderSizePixel`); gradients `UIGradient`;
  shadows `UIShadow` or a 9-slice image (`ScaleType = Slice`, `SliceCenter`).
- `ClipsDescendants` does not clip rotated objects; `CanvasGroup` does, and gives group transparency, at
  the cost of an off-screen texture. Use it for fades of whole panels, not as a default container.

## Text

- Use `FontFace` (`Font.new` / `Font.fromEnum`) and a small type scale defined once.
- Decide per label: fixed `TextSize` with `TextTruncate = AtEnd`, or wrapping with `AutomaticSize = Y`.
  `TextScaled` gives uneven sizes across neighbouring labels; if used, cap it with
  `UITextSizeConstraint`.
- Minimum about 12 px on desktop after scaling, larger on phones and TVs. Respect
  `GuiService.PreferredTextSize` where the layout can grow.
- Measure with `TextService:GetTextBoundsAsync` (yields) when a size depends on content. Check that the
  chosen font has the glyphs of every supported language.
- `RichText` only where needed, and escape player-provided strings. Text written by players and shown to
  others must be filtered on the server (`fresh-api.md`).
- Numbers that change every frame: fixed-width digits or a fixed-width label, so the HUD does not jitter.

## Images and icons

- Icons are white-on-transparent and tinted with `ImageColor3`; one atlas with `ImageRectOffset/Size`
  beats many small images. Keep padding between atlas cells to avoid bleeding.
- `ScaleType = Fit` for icons; never stretch. Draw at 1x and 2x the displayed size if crispness matters.
- Uploaded images go through moderation and need the experience to have access; a missing image is blank,
  not an error. Preload what the first screen needs with `ContentProvider:PreloadAsync`.

## Input

- Buttons: connect `Activated` (works for mouse, touch and gamepad), not `MouseButton1Click`.
- Hover effects are an enhancement: there is no hover on touch. Touch targets at least about 44 px.
- Choose prompts and layouts from `UserInputService.PreferredInput` and listen for changes; show key or
  button glyphs with `UserInputService:GetStringForKeyCode` / `GetImageForKeyCode`, or `InputActionLabel`.
- Gamepad: every interactive element is `Selectable`, the first one is selected when a menu opens
  (`GuiService.SelectedObject`), and there is a visible selection state.
- Gameplay input must stop while a menu or text box has focus: check
  `UserInputService:GetFocusedTextBox()` and the `gameProcessedEvent` argument, or enable a higher-priority
  sinking `InputContext`.
- Modal layers block clicks to what is under them with a full-screen `Active` frame.

## Motion

- Tween with `TweenService` (or the project's own motion module); cancel the previous tween on the same
  property before starting another; never create tweens every frame.
- For continuous values (health bar following health) use exponential smoothing with `dt`.
- Honour `GuiService.ReducedMotionEnabled`: keep fades, drop slides and shakes.
- With UI Styling, hover and press states belong in `StyleRule`s with property transitions, not scripts.

## Performance

- The UI is redrawn when it changes. Update a label when its value changes, not every frame; batch updates
  for many elements; avoid changing layout-affecting properties per frame.
- Hide with `Visible = false` or `Enabled = false`; do not leave transparent screens active.
- Pool list rows and feed items; destroy what is gone. Long lists: recycle rows inside a `ScrollingFrame`
  instead of creating thousands.
- `ViewportFrame`s, `CanvasGroup`s, large gradients and many `UIStroke`d text labels are the expensive
  items; count them.

## Proof

Measure, do not eyeball: after layout, for each important element check that its absolute rectangle lies
inside the safe viewport and does not intersect its neighbours, at 1920x1080, 1680x1050, 1024x768,
2560x1080 and a phone size such as 844x390. Then look at screenshots. Recipes in `verification.md`.
