# HUD and menu design

Approach this as the UI lead of a studio whose games are recognised from a single screenshot. A HUD made of
grey rounded boxes with white text in four corners is the default every generated game ships with; the
player reads it as "asset-flip". Make deliberate choices that belong to this game, and keep everything
that is not information off the screen.

## Start from the game

Before drawing, write down in a few lines:

- **The fantasy and setting**: a desert-town shooter, a neon racer and a cosy farm do not share a HUD.
  Materials, signage, instruments and typography from the game's world are where a distinct look comes
  from.
- **What the player decides second to second**, and what they must know to decide it. That is the HUD.
  Everything else belongs on a menu, on hold-to-view (scoreboard), or nowhere.
- **Viewing conditions**: bright and dark scenes behind the UI, phone at arm's length, TV across a room.

If the project already has a theme module, tokens or a style guide, design inside it. Extend it; do not
start a second visual language next to it.

## Hierarchy

Rank every element by how often it is read and how costly it is to miss:

1. Read constantly, in peripheral vision: crosshair, health, ammo. Large, high contrast, fixed position,
   readable as a shape or a bar without reading digits.
2. Glanced at: objective, timer, minimap, ability cooldowns. Medium; at the edges.
3. Occasional: kill feed, pickups, chat. Small, transient, never over the centre.
4. On demand: scoreboard, full map, settings.

One element per screen may be loud. If everything is emphasised, nothing is. When two things compete,
shrink or drop one rather than restyling both.

## Screen zones

- The centre third is the game. Nothing permanent there except the crosshair; transient feedback (hit
  marker, damage direction) is small and brief.
- Corners and edges carry persistent information. Group by meaning: "my state" (health, armour) together,
  "my weapon" (ammo, fire mode) together, "the match" (score, time) together. Proximity is the grouping;
  boxes around groups are usually unnecessary.
- Keep clear of what the platform puts on screen: the top bar at the top left, and on touch devices the
  movement stick at the bottom left and the jump button at the bottom right. Design the phone layout as its
  own arrangement, not a shrunken desktop.
- Leave margins. UI pressed against the bezel looks broken and is cut off on some displays.

## Readability over a moving 3D scene

The background is unknown and changes every frame. Pick one technique and apply it consistently:

- a dark translucent plate behind the group (strongest, heaviest);
- a thin dark outline or soft shadow on text and icons (lightest, keeps the scene visible);
- a local scrim or gradient at the screen edge behind an edge-anchored group.

Test over the brightest sky and the darkest corner of the actual map. Thin, light or decorative fonts fail
here; choose a face with sturdy strokes and distinct digits, and use one family (two at most, clearly
different in role).

## Colour is code

- A small palette: neutral text, one accent, and status colours with fixed meanings (damage, heal,
  team A, team B, rare). A colour never means two things.
- Never signal by colour alone: pair with shape, icon, position or text. Offer colour-vision presets when
  teams are colour-coded.
- Saturation is a budget. Spend it on what changes and matters now (low health, objective), not on chrome.

## Feedback and motion

- Every state change the player causes or suffers is acknowledged once, where they are already looking:
  a hit marker at the crosshair, a pulse on the ammo count when it runs low, not a banner somewhere else.
- Motion answers events. Idle UI is still. Entrances are short (0.1 to 0.2 s) and exits shorter.
- Critical alerts escalate by one channel at a time (colour, then size, then motion, then sound); do not
  fire all at once for everything.
- Numbers that jump are hard to read: animate a bar, snap the digits.

## Menus

- One primary action per screen, visually distinct and in the same place across screens. The way back is
  always in the same place.
- Navigation depth of two for common tasks. The player's current place is always indicated.
- Show state, not just options: equipped, locked (and why), new, selected.
- Empty and error states say what happened and what to do next, in the game's voice, without apology.
- Settings apply immediately where possible, with a visible current value.

## Words

- Name things as the player would, not as the code does. "Ready up", not "Set state".
- Buttons say what happens: "Buy for 250", "Leave match".
- Sentence case, short labels, no filler. All-caps only for very short tags, and never whole sentences.
- Leave room: translated strings run 30 percent longer or more.

## Tells of a generated HUD: avoid unless the brief asks

- The same rounded translucent rectangle behind every element; identical corner radius everywhere.
- A label above every value ("HEALTH", "AMMO") where an icon or position already says it.
- Health as plain "100/100" text, or a bright green-to-red gradient bar with a stroke.
- Default font, `TextScaled` text of uneven sizes, emoji as icons.
- Everything centred, or one element in each corner regardless of meaning.
- Neon accent on near-black for no reason connected to the game.
- Glow, gradients and drop shadows on everything; decorative lines and corner brackets that encode
  nothing.
- Kill feed, chat and notifications stacked over the gameplay area.
- Toasts and pop-ups for events the player already saw happen.

## Process

1. **Plan** in a short note: the list of information by rank; a palette of 4 to 6 named colours with roles;
   type family and a scale of 4 to 5 sizes; spacing unit; the readability technique; and an ASCII wireframe
   of each layout (desktop and phone).
2. **Review the plan against the game**: would this plan fit any other game unchanged? If yes, find the
   part that is generic and replace it with something from this game's world. Say what you changed.
3. **Build** with tokens from one module, in the engineering style of `ui-engineering.md`.
4. **Look at it**: take screenshots in play over real scenes at several resolutions. Squint: can you find
   health and ammo in half a second? Is anything over the centre? Does any text touch an edge or another
   element?
5. **Remove one thing.** Then report what the HUD shows, why it is arranged that way, and what you checked.
