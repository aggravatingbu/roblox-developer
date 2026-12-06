# Bug catalogue: symptom, likely causes, how to confirm, fix

Reproduce first and confirm the cause with a measurement before changing code. Causes are ordered by how
often they turn out to be the answer.

## Walks or falls through walls and floors

| Cause | Confirm | Fix |
| --- | --- | --- |
| Position set by `CFrame`/`PivotTo` each frame | search the mover for CFrame writes | velocity/constraints, or a real kinematic body |
| Custom controller: cast starts in contact, no skin gap | log cast distance at contact; zero or nil while touching | `assets/kinematic_body.luau` approach (`physics.md`) |
| Wall check is a single ray or a few axis rays | approach at 30 to 60 degrees and at outer corners | swept shape + overlap restore |
| Step longer than wall thickness at low FPS or high speed | cap FPS to 20 and retry | sweep previous-to-next; clamp `dt` |
| Part is `CanCollide`/`CanQuery` off, wrong collision group | inspect the part | fix the part |
| Mesh/union collision fidelity differs from the look | Studio collision-fidelity view | change fidelity or add invisible blockers |
| Client owns the character and is wrong or cheating | happens only for others/on server | server validation or Server Authority |
| Spawned or teleported inside geometry | log overlap at spawn | overlap check and nudge before enabling movement |
| Falls through on join | map not streamed/loaded when the character spawns | wait for the spawn area; anchor until ready |

## Shoots or hits through walls

- Ray starts at the muzzle, which is past the wall: cast from the camera/head.
- Server trusts the client's origin: add the head-to-origin line-of-sight check (`combat.md`).
- Ray starts inside a thin part and skips it: start behind the surface, not on it.
- Exclude list too broad (a whole map folder) or the wall is `CanQuery = false`.
- Melee uses a volume with no wall check: add a ray from attacker to target.

## Jitter, stutter, rubber-banding

| Cause | Confirm | Fix |
| --- | --- | --- |
| Update in the wrong frame phase (camera-attached object on `Heartbeat`) | jitter scales with camera speed | `BindToRenderStep` after the camera |
| Two writers to one property (script vs Humanoid/Animator/constraint) | disable one and compare | single owner; `PreSimulation` for joints |
| Server and client both move the same part | visible only in multiplayer | one authority; others interpolate |
| Network ownership switching | ownership visualisation in Studio | set owner explicitly |
| Smoothing without `dt` | changes with FPS cap | `1 - math.exp(-k * dt)` |
| Snapping to ground/skin alternates each frame | log position while standing still | tolerance band (hysteresis) around the target gap |
| Positions far from the origin | worse at 10,000+ studs | keep the play area near the origin; larger tolerances |

## Behaviour depends on frame rate

Speed or jump height changes with FPS, cooldowns drift, recoil differs: per-frame increments, frame
counting, `task.wait()` used as a clock, Euler integration of jumps. Cap FPS at 20/60/240 and compare
numbers; fix with `dt`, timestamps and the half-step gravity form (`character-movement.md`).

## Flings, launches, spinning

- Unanchored part teleported into another: move by constraints or check overlap first.
- Welds between parts that also collide with each other: `NoCollisionConstraint` or collision groups.
- `MaxForce`/`MaxTorque` set to huge values on movers: use finite values and `Responsiveness`.
- NaN in a velocity or CFrame (from `.Unit` of a zero vector, division by zero): validate inputs.
- Massless misuse or tiny-mass parts carrying big forces.
- Character collides with its own tool or view model: collisions off on held models.

## Stuck or sticky movement

Catches on seams between floor parts (no skin gap, or sphere cast normals on edges); cannot climb small
steps (no step handling); slides down slopes while idle (gravity applied while grounded); stops dead at
wall corners (velocity not projected onto the crease). All are covered by the kinematic body tests.

## UI

| Symptom | Cause | Fix |
| --- | --- | --- |
| Off screen or overlapping on some devices | pixel offsets without scale, or scale without constraints; safe area ignored | one scaling strategy; `ScreenInsets` |
| Disappears or resets on death | `ResetOnSpawn = true`; scripts hold references to destroyed clones | `ResetOnSpawn = false`; build once |
| Wrong layer order | `ZIndexBehavior` Global vs Sibling; `DisplayOrder` | set explicitly |
| Text tiny, huge or uneven | `TextScaled` | fixed sizes or `UITextSizeConstraint` |
| Text cut off | fixed width, long locale | truncate or wrap on purpose; test the longest string |
| Blurry icons | stretched images, non-integer sizes | `Fit`, 2x assets, whole-pixel positions |
| Clicks pass through / gameplay input fires in menus | no `Active` blocker; input not gated | modal frame; check focus and `gameProcessedEvent` |
| Positions read as zero | `AbsoluteSize` read before layout | defer one frame |
| Works with mouse only | `MouseButton1Click`, hover-only affordances | `Activated`, `Selectable` |
| Image missing | not moderated/permitted, wrong id type (decal vs image) | use the image id; preload; fallback |

## Networking and data

- Works in Studio solo, breaks in a real server: code assumed zero latency or client-side authority;
  instance not replicated yet (`WaitForChild`), streaming.
- Remote fires before the listener exists: connect first, or use state that late listeners can read.
- Duplicate rewards or actions: no server-side cooldown or idempotency key.
- Data loss: no `BindToClose` save, save after a failed load, no retry, two servers writing one key
  without `UpdateAsync`.
- Error after a yield: player left or character died while waiting.

## Leaks and slowdowns over time

Frame time or memory grows per round or per respawn: connections made per life and never disconnected,
per-player tables never cleared, effects never destroyed, loops started per character that never end.
Count instances and connections after 1 and after 20 rounds.

## Animation

- Track does not play: loaded on `Humanoid` instead of `Animator`, wrong owner of the animation asset,
  priority lower than the default animations.
- Pose code breaks after the 2026 joint upgrade: it looks for `Motor6D` or writes `C0`; handle
  `AnimationConstraint` (`fresh-api.md`).
- Script-driven joint motion is overwritten: write `Transform` in `PreSimulation`.
