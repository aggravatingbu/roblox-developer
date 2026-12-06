# Performance

Measure first. An optimisation without a before and after number is a guess that makes code worse.

## Budgets

- A frame at 60 FPS is 16.7 ms for everything: scripts, physics, animation, rendering. Phones have less
  of everything. Scripts should be a small slice of that, not the bulk.
- Server heartbeat is 60 Hz; a slow server makes every player lag. Server memory and client memory are
  both finite, and phones are the floor.
- Network: reliable remotes are for events; continuous state belongs in unreliable events or in the
  engine's own replication, at the lowest rate that looks right.

## Tools

| Question | Tool |
| --- | --- |
| Which script costs time? | Developer Console (F9) > Script Profiler, client and server |
| What happens inside a slow frame? | MicroProfiler (Ctrl+F6 in Studio, Ctrl+Alt+F6 in the client); pause and read the scopes |
| Where is memory going? | Developer Console > Memory; Luau heap snapshots |
| Is it the scene? | Scene Analysis; Studio's render stats |
| How long does this function take? | `os.clock()` around it, or `debug.profilebegin("Name")` / `debug.profileend()` to label it in the MicroProfiler |
| Network volume | Developer Console > Network; MicroProfiler network view |

With the Studio MCP server, the `rbx-perf-profiling` and `rbx-scene-analysis` skills read these for you.
Test on the weakest target device, or with the Device Simulator and a throttled network, not only on a
desktop in Studio.

## Usual causes, in the order they are usually found

Scripts
- Work every frame that could be event-driven or done every N-th frame (searches, `GetDescendants`,
  `FindFirstChild` chains, string building, table allocation).
- Many separate per-frame connections each doing a little, instead of one loop over a list.
- Polling with `task.wait()` loops. Tweens or instances created per frame.
- Expensive queries per entity per frame: batch, stagger across frames, or cull by distance first.

Leaks
- Connections not disconnected; tables keyed by players or instances never cleared; instances parented to
  `nil` but still referenced; threads waiting forever. Symptom: memory or frame time that climbs with
  session length or with each round. Test by running ten rounds and comparing counts.

Physics
- Too many unanchored parts; complex `CollisionFidelity` on meshes that do not need it; parts with
  `CanTouch`/`CanQuery` on that are never queried; constraints fighting each other.
- Debris that is never removed. Anchor or destroy what has come to rest.

Rendering
- Draw calls from many unique meshes, materials and textures; transparent parts overlapping; many shadow-
  casting lights; particle emitters with high rates; large `ViewportFrame`s and `CanvasGroup`s.
- Instancing helps: reuse the same mesh and material. Turn `CastShadow` off on small or interior parts.

Humanoids
- Each Humanoid is costly. For crowds or simple NPCs, disable unused states, avoid name/health displays,
  or use an animated model without a Humanoid.

Replication
- Changing properties of replicated instances every frame on the server; large instance trees parented
  one part at a time (build the model first, then parent it once); remotes fired per frame per player.
- Effects created on the server. Fire one event and build the effect on each client.

Loading and memory
- Everything in the place at start. Use instance streaming, and keep rarely used assets in storage until
  needed.

## Patterns

- **Pool** short-lived instances (bullet holes, tracers, feed rows, sounds): keep a list of hidden ones,
  reuse, cap the total.
- **One update loop** per system iterating over a dense array; remove with swap-and-pop.
- **Stagger**: update a fraction of the entities each frame; far ones less often.
- **Cache** what does not change: params objects, `TweenInfo`, references, computed layout.
- **Move visual work to clients**; keep the server for rules.
- **Parallel Luau (Actors)** only for heavy, independent computation, after profiling shows it is needed.
- `--!native` on a hot, numeric, annotated module after measuring; it trades memory for speed.

## Reporting

State the scenario, the device or setting, the metric before, the metric after, and how it was measured.
"Should be faster" is not a result.
