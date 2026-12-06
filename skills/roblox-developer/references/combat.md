# Combat: hitscan, projectiles, melee

Read `architecture.md` (remote contract) and `physics.md` (query behaviour) first. Engine facts are there;
the patterns below are common practice, not engine guarantees.

## Division of labour

| Client | Server |
| --- | --- |
| reads input, plays the shot instantly (sound, muzzle flash, tracer, predicted impact) | owns weapon state: equipped item, ammo, fire interval, reload, spread seed |
| sends intent: weapon id, aim origin, aim direction, shot number | validates the intent, performs the authoritative cast, applies damage |
| shows the confirmed result when the server answers | tells the shooter the result and tells others only what they may know |

The client never sends a victim, a damage number or a hit position that the server takes on trust.

## Hitscan

- Cast from the **camera** (or head), not from the gun model. The muzzle can be inside or beyond a wall
  while the player's eye is not; the tracer may be drawn from the muzzle to the hit point for looks.
- Direction = camera look vector plus spread. Generate spread from a shared pure function and a seed both
  sides know, so the server can reproduce it instead of trusting a client-chosen direction.
- One reusable `RaycastParams` excluding the shooter's character, view model and effect folders. Decide
  what else is transparent to bullets (triggers, glass, teammates) by collision group, not by name checks
  after the hit.
- Penetration: after a hit, cast again from just past the hit point, inside the same loop, with a budget.
  Remember a ray starting inside a part skips that part.

Server validation, in this order:

1. Rate: token bucket per player, and per-weapon fire interval from server tables (allow a small tolerance
   for network jitter, e.g. 25 ms).
2. Types and finiteness of every argument; direction length is 1 within 0.01.
3. State: alive, weapon equipped and owned, ammo available, not reloading, round is live.
4. Origin plausibility: within a few studs of the server's position of the shooter's head.
5. **Line of sight from the server's head position to the claimed origin**: cast that segment; if it hits
   world geometry, the claimed origin is on the other side of a wall. Reject or cast from the head instead.
   Checking distance alone lets a shot start on the far side of a thin wall.
6. Authoritative cast from the accepted origin along the direction with the weapon's range.
7. Damage from server tables (body part multipliers, falloff), applied through one function that also
   handles kills, assists and friendly fire.

Lag compensation (rewinding other characters to where the shooter saw them) is a design decision with
trade-offs. If the project does not have it, do not add it silently; say that shots are judged against
current server positions and that fast-strafing targets will need leading at high ping.

## Projectiles

- Simulate as data: position, velocity, age. Each step, cast from the previous position to the next
  (`Raycast`, or `Spherecast` for a fat projectile) and move the visual to match. Never a fast physical
  part with `Touched`.
- Step with `dt`, clamp `dt`, and split very long steps. Gravity as in `character-movement.md`.
- Authority: the server simulates the real projectile; the client simulates a cosmetic twin started at
  fire time. For slow, dodgeable projectiles show the server's version to everyone else.
- Remove on hit, on max age and on leaving the map. Pool the visuals.
- Explosions: overlap query for candidates, then a line-of-sight ray to each so walls protect.

## Melee

- Decide the hit at the **contact moment** of the animation, not when the button is pressed. Use an
  animation marker or a time offset from the swing start that the server also knows.
- Volume: `GetPartBoundsInBox`/`GetPartsInPart` in front of the attacker, or a short `Blockcast`/sphere
  sweep along the blade's path between two frames. One hit per target per swing (keep a set).
- Server checks: swing was started legitimately, contact arrives inside a window around the expected time,
  attacker and target are within reach on the server, and there is no wall between them (ray from attacker
  to target).
- Never parent a damaging hitbox part to a character and rely on `Touched`: the owner controls when it
  fires.

## Feel, without lying

- Predict your own shot effects immediately; confirm damage numbers and kill feed from the server.
- Hit markers come from the server's answer. If prediction disagrees, the server wins quietly.
- Recoil, spread growth and recovery are functions of time and `dt`, identical at any frame rate.
- Camera shake is additive and decays to exactly zero.
- Sounds for other players' shots are positioned at the shooter, sent unreliably or batched.

## Checks to run

- Shoot at a target standing behind a 0.2-stud wall from 1 stud away, from both sides: no damage.
- Send the fire remote from a test client with the origin 5 studs through a wall: rejected.
- Fire at maximum rate for 10 seconds: server-side shot count equals `duration / interval` within one.
- Send NaN, a table and a huge vector as arguments: no error in the server log, no effect.
- Hold fire at 30 and 144 FPS: same shots per second, same spread pattern size.
