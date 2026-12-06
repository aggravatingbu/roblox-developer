# Verification

Cheapest first; stop only when the acceptance criterion has been observed.

## 1. Static

- Use the project's own lint/analysis command if it has one.
- `luau-analyze <files>` (from luau-lang/luau releases) catches syntax errors and typos without Studio.
  Without Roblox type definitions it reports every engine global and type as unknown: filter those, or use
  `luau-lsp analyze` with Roblox definitions for real type checking. Syntax errors and unknown *local*
  names are the signal.
- Read the diff once more against the "agent's handwriting" list in `SKILL.md`.

## 2. Pure logic without Studio

Modules with no engine calls (state machines, cooldown tables, spread maths written with plain numbers)
run under the standalone `luau` binary. Keep such logic in shared modules so it can be tested this way
with a handful of `assert`s. Engine data types (`Vector3`, `CFrame`) do not exist there.

## 3. In the engine

Find out how the project gets sources into the place (Rojo, Script Sync, a build script) and sync before
testing; testing a stale place proves nothing. Warn the user before launching Studio if they may have the
same place open.

**Studio command line** (documented at `/docs/studio/cli.md`):

```
RobloxStudioBeta.exe --task RunScript --localPlaceFile <copy of place> --runScriptFile <script.luau> --outputFile <out.log> --quitAfterExecution
```

- The executable is under `%LOCALAPPDATA%\Roblox\Versions\version-*\`. Paths must be absolute.
- The script runs in the **edit** DataModel with command-bar permissions: it can build geometry, call
  spatial queries, read and set properties, and insert test scripts. Physics does not step in edit mode;
  what you integrate yourself (as the kinematic test does) works.
- Always run against a temporary copy of the place, never the user's file.
- `print` output reaches `--outputFile`; end with a unique marker line and have the runner wait for it.
- To test in play, the script calls `game:GetService("StudioTestService"):ExecutePlayModeAsync(args)`
  after inserting a server `Script` and a client `LocalScript` (set their `Source`); the server ends the
  session with `StudioTestService:EndTest(value)`. `ExecuteMultiplayerTestAsync(n, args)` starts several
  clients. In one attempt on Studio 0.749 the value passed to `EndTest` did not come back from
  `ExecuteRunModeAsync` and the cause was not found, so also `print` a marker with the verdict from the
  server and read it from the output file or the Studio log (`%LOCALAPPDATA%\Roblox\logs`).
- Drive input in play tests with `VirtualInputManager` (available at this permission level) and assert on
  state (attributes, positions), not on timing guesses. Use `task.wait` with generous bounds and poll for
  the condition with a timeout.

**Studio MCP server** (built into Studio; enable under Assistant > Manage MCP Servers; on Windows the
client command is `cmd.exe /c %LOCALAPPDATA%\Roblox\mcp.bat`). When connected it gives `execute_luau`
(Edit, Client or Server), `start_stop_play`, `get_console_output`, `screen_capture`,
`user_keyboard_input`, `user_mouse_input`, `character_navigation`, `inspect_instance`,
`search_game_tree`. Every call takes a `studio_id` from `list_roblox_studios`. Prefer it when available:
it tests the place the user actually has open, so do not save or modify that place beyond what was asked.

## Physics and movement recipes

Run each at 20, 60 and 240 steps per second (simulate the steps yourself, or cap FPS), and compare numbers.

| Claim | Measurement |
| --- | --- |
| Speed is S | distance over 2 s of held input divided by time, within 2 percent |
| Jump height is H | maximum of (position.Y - start.Y) over the jump, within 0.05 |
| Frame-rate independent | the two rows above differ by under 2 percent between 20 and 240 steps/s |
| Cannot pass walls | walk and sprint into walls 0.05, 0.2 and 2 studs thick at 0, 30, 60 and 85 degrees, including a wall rotated off-axis; signed distance to the wall face never drops below the collider radius |
| Corners hold | push into a 90 and a 30 degree inner corner from many directions; stays inside, comes to rest |
| Steps and slopes | climbs every step up to the limit at full speed, refuses the next size; walks the steepest allowed slope up and down without leaving the ground; refuses a steeper one without climbing |
| Ledges | leaves the ground within one step of the edge; lands exactly on the lower floor |
| No sinking or creeping | stand still for 10 s: position changes by less than 0.001 |
| Projectile cannot skip a target | fire at a 0.2-stud plate at maximum speed and minimum frame rate |

`assets/kinematic_body_test.luau` implements most of these and prints one PASS/FAIL line each; reuse its
structure (build geometry in a scratch folder high above the map, loop over a matrix, keep the worst
value) for other systems.

## UI recipes

- **Bounds**: after layout settles (`task.wait()` twice), for each named element assert its
  `AbsolutePosition` and `AbsoluteSize` rectangle lies inside the viewport minus the insets.
- **Overlap**: pairwise rectangle intersection among elements that must not touch.
- **Text fit**: `TextFits` is true (or `TextBounds` is within `AbsoluteSize`) for every label with the
  longest expected string.
- **Resolutions**: repeat at 1920x1080, 1680x1050, 1024x768, 2560x1080 and 844x390. The Device Simulator
  (or the MCP `rbx-device-simulator-lua` skill) changes the viewport; if the UI root can be parented to a
  fixed-size frame, a test can loop over sizes without it.
- **Screenshots**: capture and actually look at them: over a bright and a dark scene, with full and empty
  values, with the longest names.
- **Input**: every button reachable by gamepad selection; menus block gameplay input while open.

## Networking and data recipes

- Fire each remote from a test client with wrong types, NaN, out-of-range values and at 100 calls per
  second: the server log stays clean and state does not change.
- Leave and rejoin mid-action; die during every timed action; respawn 20 times and compare connection and
  instance counts with the first life.
- With two or more clients (`ExecuteMultiplayerTestAsync` or Studio's server + clients test): what one
  player does is seen by the other, and only what should be.

## Reporting

List the exact commands or scenarios, the numbers observed, and anything skipped with the reason. If a
check failed before your change too, show the same check on the untouched version. If nothing could be
run, say that plainly and give the reviewer steps with expected values.
