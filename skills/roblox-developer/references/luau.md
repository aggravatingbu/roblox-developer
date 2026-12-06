# Luau

Luau is not Lua 5.1 with extras bolted on; write it as its own language.

## Syntax you should be using

```lua
--!strict
local Players = game:GetService("Players")

type Weapon = { id: string, damage: number, range: number, auto: boolean? }
export type Result<T> = { ok: true, value: T } | { ok: false, reason: string }

local function clampDamage(weapon: Weapon, distance: number): number
	local falloff = if distance > weapon.range then 0 else 1 - distance / weapon.range
	return math.floor(weapon.damage * falloff + 0.5)
end

for index, player in Players:GetPlayers() do -- generalized iteration: no pairs/ipairs needed
	print(`{index}: {player.Name}`) -- string interpolation
end

local count = 0
count += 1 -- compound assignment
for _, value in { 1, 2, 3 } do
	if value % 2 == 0 then continue end
end
```

- `if cond then a else b` is an expression. `a and b or c` is wrong when `b` can be `false` or `nil`.
- `local x: number? = nil`; narrow with `if x then` or `assert(x, "message")`.
- Cast with `value :: Type` only where you know more than the checker.
- `table.freeze` constant tables; `table.clone`, `table.find`, `table.create(n)`, `table.clear`.
- `math.clamp`, `math.sign`, `math.round`, `math.lerp`, `math.map`; `Vector3.zero/one/xAxis/yAxis/zAxis`.
- Type-check modes: `--!strict`, `--!nonstrict` (default), `--!nocheck`. `--!native` only on measured hot
  numeric code; `--!optimize 2` is rarely needed.

## Idioms

- Services: `game:GetService("Name")` once at the top, never `game.Workspace`. `workspace` global is fine.
- Modules return one table or one function. No globals, no `_G`, no `shared` for wiring.
- Constructors: `local self = setmetatable({}, Class)` with `Class.__index = Class`; give the class a
  `Destroy` method that disconnects and clears everything it created.
- Prefer early returns to nested `if`. Prefer data tables to chains of `elseif`.
- Requiring: `require(script.Parent.Module)` or the project's existing convention. On the client, use
  `WaitForChild` for instances that replicate; on the server they already exist.
- Names say what the value is. Loop variables `i`, `_`, and short maths names (`dt`, `cf`) are fine.

## Gotchas that cause real bugs

- `#t` is only defined for arrays without holes. Removing with `t[i] = nil` in the middle breaks it; use
  `table.remove`, or swap-remove when order does not matter.
- Do not add or remove keys of the table you are iterating (assigning `nil` to the current key is allowed).
- `0` and `""` are truthy. Only `nil` and `false` are falsy.
- NaN: `x ~= x`. A NaN in a `CFrame` or velocity corrupts an assembly; check inputs with `math.isnan` or
  `x == x` and `math.abs(x) < math.huge`.
- `Vector3.zero.Unit` is NaN. Check `Magnitude > 1e-4` before `.Unit`.
- `math.acos` needs its argument clamped to [-1, 1].
- Float equality: compare with a tolerance.
- Instances as table keys keep the instance alive in memory; clear the entry when the instance goes away.
- Closures in loops capture the loop variable per iteration (fine), but a connection made in a loop lives
  until you disconnect it.
- `os.clock()` for measuring durations, `workspace:GetServerTimeNow()` for time shared between server and
  clients, `time()` inside a Server Authority simulation, `os.time()` for wall-clock seconds. `tick()` is
  legacy.
- `task.wait(n)` resumes on a later `Heartbeat`, at least `n` seconds later: never count frames with it and
  never use it as a timer for gameplay simulation. Accumulate `dt` instead.
- Anything that yields (`WaitForChild`, `:Wait()`, `InvokeServer`, DataStore calls) can resume after the
  player left or the character died. Re-validate after every yield.

## Errors

```lua
local ok, result = pcall(store.GetAsync, store, key)
if not ok then
	warn(`profile load failed for {key}: {result}`)
	return nil
end
```

- `pcall` only around calls that fail for external reasons. Do not blanket-wrap your own logic: a swallowed
  error is a silent bug.
- `error("message", 2)` to blame the caller; `assert(cond, "message")` for programmer mistakes.
- `xpcall(fn, debug.traceback)` when you need the stack in the log.
- Warn once per cause, not every frame.

## Performance habits (only where it is hot)

- Per-frame code allocates nothing it does not need: reuse `RaycastParams`/`OverlapParams`, tables and
  `TweenInfo`; do not build closures or strings in the loop.
- Cache instance lookups outside the loop. Property reads and writes cross into the engine and are far
  slower than local arithmetic.
- Setting a property to the value it already has can still cost replication or layout; compare first when
  it is per frame.
- Measure with `os.clock()` or the Script Profiler before and after. Do not "optimise" unmeasured code.
