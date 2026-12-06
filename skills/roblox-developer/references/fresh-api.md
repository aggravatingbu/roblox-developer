# Current API: where to look and what changed

Facts here were read from create.roblox.com on 2026-12-06 or run in Studio 0.749. Roblox ships weekly:
treat this file as a pointer, and the live pages as the truth.

## Live sources (fetch them)

| Need | URL |
| --- | --- |
| What changed recently and what to prefer | `https://create.roblox.com/docs/best-practices.json` (read `guidance` of each relevant feature; `status: beta` may need the user to enable it and may not work when published) |
| Find a page by question | `https://create.roblox.com/docs/api/search?q=<percent-encoded question>` (JSON; an `error` field means a malformed request, not "no results") |
| Any page as Markdown | append `.md` to its URL, e.g. `https://create.roblox.com/docs/reference/engine/classes/WorldRoot.md` |
| Index of all pages | `https://create.roblox.com/docs/llms.txt` (large); engine index `/docs/reference/engine/llms.txt` |
| Deprecated members (593 on 2026-12-06) | `https://create.roblox.com/docs/reference/engine/deprecated.md` |
| Weekly release notes | `/docs/en-us/updates/pending.md` and the dated pages in `llms.txt` |

Never guess a documentation URL: a wrong path returns an HTML 404 page. Search instead.
Engine APIs (Luau, `game:GetService`) and Open Cloud APIs (HTTP with an API key, from outside Roblox) are
separate systems with separate indexes.

If the Roblox Studio MCP server is connected, `http_get` and the `rbx-docs-search` skill reach the same
documentation, and `execute_luau` can confirm that a class or member exists in the installed build:

```lua
print(pcall(Instance.new, "InputAction"), pcall(function() return workspace.AuthorityMode end))
```

## What changed, newest first

| Area | Now | Instead of |
| --- | --- | --- |
| R15 joints (stable 2026-12-01; forced for all R15 on 2027-02-18) | Joints may be `AnimationConstraint`. Find joints by class, pose with `joint.Transform` in a client `PreSimulation` handler, use `IKControl` for look-at, find attachments with `FindFirstChild(name, true)` | `IsA("Motor6D")` checks, writing `C0`/`C1`, moving rig attachments, ragdolls that swap Motor6Ds |
| Player-written text shown to others (2026-11-19) | Server-side `TextService:FilterStringAsync` then `GetNonChatStringForBroadcastAsync`; one submission per player per 60 s | Unfiltered signs, pet names, titles |
| Animation (2026-07-15) | Animation graphs driven with `AnimationTrack:SetParameter` | Script state machines that blend tracks with `AdjustWeight` |
| Netcode (2026-07-09) | Server Authority: `Workspace.AuthorityMode = Server`, shared module bound with `RunService:BindToSimulation`, state in attributes, `time()` | `SetNetworkOwner` as anti-cheat, hand-written speed checks, gameplay on `Heartbeat` |
| Input (2026-06-11) | Input Action System: `InputContext` > `InputAction` > `InputBinding` | `ContextActionService` (being sunset), `UserInputService.InputBegan` for gameplay actions |
| Characters (2026-04-08) | Character Controller Library (abilities on `ControllerManager`); its doc page still labels it beta, so check before relying on it | `Humanoid.WalkSpeed`/`ChangeState` hacks for custom movement |
| UI (2026-01-20) | `StyleSheet`, `StyleRule`, `StyleLink`, `StyleQuery`; transitions via `SetPropertyTransitions` | Per-object colours and fonts, hover tweens in scripts |
| Input device (2025-10-14) | `UserInputService.PreferredInput` and its changed signal | `TouchEnabled`, `KeyboardEnabled`, `LastInputType` guesses |
| Audio (2024-09-10) | `AudioPlayer` (set `Asset`) wired to `AudioEmitter`/`AudioDeviceOutput`; `Sound` still works | New systems built on `Sound` when acoustic simulation matters |
| Spatial queries | `RaycastParams.ExcludeInstances` / `IncludeInstances` (usable together), `Margin`, `SizeGradient` | `FilterDescendantsInstances` + `FilterType` (superseded, still work) |
| Collision groups | `workspace:RegisterCollisionGroup`, `workspace:CollisionGroupSetCollidable`, `part.CollisionGroup = "Name"` | `PhysicsService:CreateCollisionGroup`, `SetPartCollisionGroup`, `CollisionGroupId` |

## Replace on sight

| Old | Current |
| --- | --- |
| `wait`, `spawn`, `delay` | `task.wait`, `task.spawn` / `task.defer`, `task.delay` |
| `BasePart.Velocity`, `RotVelocity` | `AssemblyLinearVelocity`, `AssemblyAngularVelocity` |
| `BodyVelocity`, `BodyPosition`, `BodyGyro`, `BodyForce` | `LinearVelocity`, `AlignPosition`, `AlignOrientation`, `VectorForce` |
| `Model:SetPrimaryPartCFrame`, `GetPrimaryPartCFrame` | `Model:PivotTo`, `Model:GetPivot` |
| `Humanoid:LoadAnimation` | `Animator:LoadAnimation` |
| `Player:LoadCharacter` | `Player:LoadCharacterAsync` |
| `workspace:FindPartOnRay*`, `Region3` queries | `workspace:Raycast`, `GetPartBoundsInBox`, `GetPartsInPart` |
| `GuiObject:TweenPosition/TweenSize`, `Draggable` | `TweenService`, `UIDragDetector` |
| `MarketplaceService:GetProductInfo`, `Player:IsInGroup`, `GetRankInGroup` | the `...Async` versions |
| `Instance:Remove`, lowercase aliases (`findFirstChild`) | `Destroy`, PascalCase |
| `Lighting.Technology` | `Lighting.LightingStyle` |
| `getfenv`, `setfenv` | none; they also disable optimisations |

## Things observed in Studio 0.749 (2026-12-06)

- Exist and are creatable: `UIShadow`, `UIFlexItem`, `UIDragDetector`, `StyleSheet/Rule/Link/Derive/Query`,
  `InputContext/Action/Binding`, `InputActionLabel`, `ControllerManager`, `AnimationConstraint`, `IKControl`,
  `CanvasGroup`, `Path2D`, `UnreliableRemoteEvent`, `AudioPlayer`, `ParticleEmitter2D`, `ProceduralModel`.
- `GuiService` has `ViewportDisplaySize`, `PreferredTextSize`, `ReducedMotionEnabled`, `PreferredTransparency`.
- Luau has `math.lerp`, `math.map`, `math.isnan`, the `vector` library and `buffer`.
- Defaults: `workspace.Gravity` 196.2; a new `Humanoid` has `WalkSpeed` 16, `JumpHeight` 7.2, `JumpPower` 50.
  A `ScreenGui` made with `Instance.new` has `ZIndexBehavior = Global` and `ResetOnSpawn = true`; set both
  explicitly.
