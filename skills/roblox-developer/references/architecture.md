# Architecture: client, server, shared

## Where things live

| Container | Runs / visible | Put here |
| --- | --- | --- |
| `ServerScriptService` | server only | game rules, data, validation, anything secret |
| `ServerStorage` | server only | maps and assets cloned on demand, server-only modules |
| `ReplicatedStorage` | both; fully readable by any client | shared modules (tuning, maths, types), remotes, client-needed assets |
| `StarterPlayerScripts` | each client, once per session | controllers, input, camera, UI logic |
| `StarterCharacterScripts` | each client, every spawn | only per-life code |
| `StarterGui` | cloned to `PlayerGui` on spawn | ScreenGuis (mind `ResetOnSpawn`) |
| `ReplicatedFirst` | client, before anything else | loading screen only |

One entry script per side that requires modules in a defined order beats many independent scripts whose
start order is undefined. Follow whatever the project already does.

Shared modules must be pure with respect to side: the same function gives the same answer on client and
server (ballistics, movement maths, cooldown tables). That is what lets the server re-run a client's claim.

## The remote contract

Client-to-server traffic is hostile input. For each remote write down: who may call it, in which state,
how often, and the type and range of each argument. Then enforce exactly that.

```lua
--!strict
local MAX_ORIGIN_DRIFT = 6

local function finiteVector(v: unknown): boolean
	return typeof(v) == "Vector3" and v.X == v.X and v.Y == v.Y and v.Z == v.Z and v.Magnitude < 1e5
end

local buckets: { [Player]: { tokens: number, at: number } } = {}
local function allow(player: Player, perSecond: number, burst: number): boolean
	local now = os.clock()
	local bucket = buckets[player]
	if not bucket then
		bucket = { tokens = burst, at = now }
		buckets[player] = bucket
	end
	bucket.tokens = math.min(burst, bucket.tokens + (now - bucket.at) * perSecond)
	bucket.at = now
	if bucket.tokens < 1 then return false end
	bucket.tokens -= 1
	return true
end

local function onFire(player: Player, origin: unknown, direction: unknown)
	if not allow(player, 12, 4) then return end
	if not (finiteVector(origin) and finiteVector(direction)) then return end
	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	if not (head and head:IsA("BasePart")) then return end
	local from, dir = origin :: Vector3, direction :: Vector3
	if math.abs(dir.Magnitude - 1) > 0.01 then return end
	if (from - head.Position).Magnitude > MAX_ORIGIN_DRIFT then return end
	-- weapon state, ammo and fire interval come from server tables, never from the client
end
```

Remember to clear `buckets[player]` on `PlayerRemoving`.

- `RemoteEvent`: ordered and reliable. `UnreliableRemoteEvent`: may drop or reorder; use for high-rate
  cosmetic state (aim pose, effects). `RemoteFunction`: client-to-server only; never `InvokeClient` from the
  server, a client can hang it forever.
- Remote arguments lose metatables, functions and mixed-key tables; instances that the other side cannot
  see arrive as `nil`.
- Remotes and attribute/property replication are not ordered relative to each other.
- Send what changed, not whole state every frame. Batch. Keep reliable traffic low-rate.
- Replicate state as attributes or values when late joiners need it; use events for one-off moments.
- The server tells a client only what that player is allowed to know (no enemy positions through
  `FireAllClients` if they are meant to be hidden).

## Player and character lifecycle

```lua
local Players = game:GetService("Players")

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid.Died:Once(function()
		-- per-life cleanup
	end)
end
local function onPlayer(player: Player)
	player.CharacterAdded:Connect(function(character) onCharacter(player, character) end)
	if player.Character then onCharacter(player, player.Character) end
end
Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do task.spawn(onPlayer, player) end -- players already here
Players.PlayerRemoving:Connect(function(player)
	-- save, then drop every table entry keyed by this player
end)
```

- Always handle players who joined before the script ran, and characters that already exist.
- State that must survive death belongs to the player (server table or attributes), not the character.
- With `StreamingEnabled` (on by default in new places, required by Server Authority), distant instances do
  not exist on the client: `WaitForChild` with care, never index deep paths blindly, and expect client
  raycasts to miss unstreamed geometry.

## Data

- One key per player built from `UserId` with a fixed prefix (`"User_" .. player.UserId`).
- Load once on join inside `pcall` with retry; if loading failed, mark the session as not saveable so an
  empty profile never overwrites real data.
- `UpdateAsync` for read-modify-write. Autosave on an interval, on leave, and in `game:BindToClose`.
- Version the schema and migrate on load. Never store instances; store ids.
- In Studio, DataStores need "Enable Studio Access to API Services" and a published place; design the code
  to run without them.

## Cleanup

Give every system a single owner object that stores its connections, instances and threads and releases
them in `Destroy`. If the project has a janitor/maid/trove utility, use it; if not, a plain array of
connections is enough. A leak in Roblox is almost always a connection or a table entry that outlived its
instance.

## Server Authority mode (competitive games)

When `Workspace.AuthorityMode` is `Server`, the engine runs the simulation on the server and predicts it on
clients with rollback. It needs to be switched on by the user in Studio (it turns on its prerequisites:
next-generation replication, Input Action System player scripts, deferred signals, fixed simulation,
streaming). Rules that follow from rollback:

- Gameplay lives in a `ReplicatedStorage` ModuleScript required by both a Script and a LocalScript and
  bound with `RunService:BindToSimulation(function(dt) ... end)`.
- Read input from `InputAction`s cloned under each `Player`, not from `UserInputService` events.
- Custom state goes in attributes on predicted instances, written only inside the bound function (limits:
  first 64 attributes, names and string values up to 50 characters).
- Use `time()`; other clocks do not rewind.
- Only members marked "Simulation Access" may be touched inside the bound function. `Destroy` and
  reparenting are not among them: record intent in an attribute and act in `PostSimulation`.
- Look up animation tracks each frame with `Animator:GetTrackByAnimationId`; do not cache them.
- Sounds and effects run in `RenderStepped` from the simulated state and must tolerate a misprediction.

Read `https://create.roblox.com/docs/projects/server-authority.md` before building on it. Do not mix it
into a project that uses client-owned characters without the user's decision.
