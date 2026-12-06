# Physics, collisions and spatial queries

Lines marked **[run]** were observed in Studio 0.749 on 2026-12-06 in edit mode with anchored parts.
Lines marked **[docs]** come from create.roblox.com and were not measured. Engine rigid-body tunnelling
thresholds were not measured: test your own case.

## The model

- Parts joined by welds, `Motor6D`s or rigid constraints form one **assembly**. Velocity, mass and network
  ownership belong to the assembly. Read and write `AssemblyLinearVelocity`, `AssemblyAngularVelocity`,
  `AssemblyMass`, `ApplyImpulse`.
- **Anchored** parts never move by physics and are always server-owned. Moving an anchored part by `CFrame`
  pushes nothing reliably and fires no `Touched`. **[docs]**
- Setting `CFrame` on an unanchored assembly teleports it; if it lands inside something the solver ejects
  it, sometimes violently.
- Physics runs at 240 Hz by default; `Workspace.PhysicsSteppingMethod = Adaptive` lets easy assemblies run
  at 60 Hz. Use Fixed for racing, destruction and precise mechanisms. **[docs]**
- Assemblies at rest go to sleep and stop simulating until disturbed. **[docs]**
- Units: studs, seconds; default gravity 196.2 studs/s^2 **[run]**.

## Moving things: pick the right tool

| Goal | Use |
| --- | --- |
| Constant or target velocity | `LinearVelocity`, `AngularVelocity` |
| Go to / hold a pose | `AlignPosition`, `AlignOrientation` (with sensible `MaxForce`, `Responsiveness`) |
| A push | `ApplyImpulse` once, or `VectorForce` over time |
| Doors, wheels, pistons, ropes | `HingeConstraint`, `PrismaticConstraint`, `RopeConstraint`, `SpringConstraint` |
| Scripted platform that carries players | unanchored part driven by `AlignPosition`/`PrismaticConstraint`, server-owned; a `CFrame`-tweened anchored platform does not carry characters by friction |
| Purely visual motion | `TweenService` on an anchored, `CanCollide = false` part, on the client |
| A character you fully control | kinematic body, see `character-movement.md` |

Do not fight the solver by writing velocity every frame on a part that also has constraints. Do not use
the legacy `Body*` movers.

## Frame phases **[docs]**

Per frame on a client: render-step bindings and `PreRender` (camera), then `PreAnimation`,
`PreSimulation`, the physics steps, `PostSimulation`, `Heartbeat`.

- Write forces, velocities and joint `Transform`s in `PreSimulation`.
- Read the results of physics (zone checks, following a part) in `PostSimulation`.
- Position the camera and anything glued to it in a `BindToRenderStep` callback at or after
  `Enum.RenderPriority.Camera`. A view model updated on `Heartbeat` trails the camera by a frame.

## Who collides with what

| Property | Effect |
| --- | --- |
| `CanCollide` | physical collision |
| `CanQuery` | visible to raycasts, shape casts and overlap queries |
| `CanTouch` | fires `Touched` / `TouchEnded` |
| `CollisionGroup` (string) | filtered against other groups |

- Queries ignore `CanCollide` by default: a `CanCollide = false` part still stops a ray unless
  `RespectCanCollide = true` or the part has `CanQuery = false`. Transparency never matters. **[run]**
- `RaycastParams.CollisionGroup` makes the query behave like a member of that group. **[run]**
- Register all groups in one script (`workspace:RegisterCollisionGroup`, `CollisionGroupSetCollidable`),
  then assign `part.CollisionGroup`. Characters get parts added after spawn (accessories, tools): assign
  the group on `DescendantAdded` too.
- `NoCollisionConstraint` disables one pair without groups.
- `MeshPart` and union collision follows `CollisionFidelity`, not the visible mesh. For an L-shaped union
  with a 5-stud-deep notch **[run]**: `Box` and `Hull` filled the notch completely; `Default` reported the
  notch 1 stud shallower than it is; `PreciseConvexDecomposition` was exact for casts. Check walls made of
  meshes with Studio's collision-fidelity view before blaming the script.

## Spatial queries: exact behaviour

| Fact | Status |
| --- | --- |
| A ray that starts inside a part does not hit that part; it hits the next one | **[run]** |
| `Spherecast`/`Blockcast`/`Shapecast` ignore every part the shape overlaps at the start, including exact contact (gap 0); a gap of 0.00001 is detected | **[run]** |
| `RaycastParams.Margin` inflates the cast shape (a ray with a margin acts as a sphere cast); the inflated shape has the same start-overlap blindness | **[run]** |
| `Spherecast` returns the contact normal: on an edge it is tilted (e.g. (-0.6, 0.8, 0)), not a face normal. `Blockcast` returned the face normal even when only a corner of the box was over the part | **[run]** |
| `RaycastResult.Distance` of a shape cast is how far the shape travelled; `Position` is the contact point | **[run]** |
| Zero-length and NaN directions return nil without an error | **[run]** |
| Shape casts longer than 1024 studs throw; rays are documented up to 15,000 studs | **[run]** / **[docs]** |
| A sphere sliding exactly on a floor made of two flush parts got a hit on the seam; 0.001 above it did not | **[run]** |
| `GetPartsInPart` does not report exact contact; it reports 0.01 of penetration. Against a `PreciseConvexDecomposition` union it reported overlap up to about 0.05 studs before real contact | **[run]** |
| `GetPartBoundsInBox/Radius` test bounding boxes only | **[docs]** |
| `BasePart:GetClosestPointOnSurface(p)` returns `p` itself when `p` is inside, and follows `CollisionFidelity` | **[run]** |
| Parts created this frame are visible to queries immediately | **[run]** |
| `IncludeInstances = {}` matches nothing; `nil` matches everything; exclusion wins over inclusion | **[docs]**, combination **[run]** |
| With streaming, a client query cannot hit geometry that is not streamed in | **[docs]** |

Consequences:

- Keep a small gap ("skin", about 0.03 studs) between any swept shape and the world. Zero gap means the
  next cast starts in contact and is blind, and seams between parts catch.
- After any teleport, spawn or moving geometry, test for overlap explicitly before trusting a cast.
- Build one `RaycastParams` per purpose and reuse it; update its lists when the character respawns.
- Exclude your own character, view model and effect folders. Decide deliberately whether other players,
  invisible triggers and debris count.

## Tunnelling catalogue

| Cause | Fix |
| --- | --- |
| Position sampled once per frame (`if overlaps(newPos)`) | sweep from the previous position to the new one |
| Step longer than the obstacle is thick, at low frame rate | sweep; never assume 60 FPS |
| Cast starts touching or inside the wall | skin gap plus an overlap/distance check; see the kinematic body |
| Ray from the gun muzzle while the muzzle is already through the wall | cast from the camera/head, and validate head-to-origin on the server (`combat.md`) |
| `CFrame` written on a simulated part | velocity, constraints, or a kinematic body |
| Wall is `CanQuery = false`, wrong collision group, or a mesh with `Box`/`Hull` fidelity | fix the part, not the code |
| Very fast, small rigid bodies | make the projectile a scripted sweep instead of a physical part |
| Client owns the assembly and reports a position past the wall | server ownership or Server Authority; validate movement |
| Character squeezed by a moving anchored part | move it with constraints, or push characters out explicitly |

## Network ownership **[docs]**

- Unanchored assemblies near a character are handed to that player's client automatically. The owner's
  simulation is trusted: an exploiter can teleport, fling and fake `Touched` for anything they own,
  including their own character.
- `part:SetNetworkOwner(nil)` (server call, on unanchored parts only) keeps gameplay objects on the server
  at the price of latency for nearby players; `SetNetworkOwner(player)` gives a vehicle to its driver.
- Ownership flicker between two nearby players looks like stutter. Set it explicitly for anything
  players fight over.
- Under Server Authority the server owns everything and clients predict; do not use ownership as a tool
  there.

## `Touched`

Fires only from physical motion, many times per contact, and on the owner's say-so. Debounce per target,
set `CanTouch = false` where it is not needed, and re-check on the server with a query before applying
any effect. `BasePart:BindToCollisionSummaries` gives contact point, normal and relative velocity when you
need impact strength. **[docs]**
