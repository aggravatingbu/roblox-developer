# Character movement, controllers and cameras

## Choose the controller before writing code

| Option | Use when | Cost |
| --- | --- | --- |
| Default `Humanoid` | ordinary walking and jumping with tuned numbers | limited control over acceleration and air movement |
| Character Controller Library (abilities on `ControllerManager`) | custom abilities (dash, slide, wall-run) on top of engine collision; check its beta status in `fresh-api.md` | must be enabled in Avatar Settings by the user |
| Humanoid in `Physics` state, your own forces on the root | you want engine collision but your own acceleration model | you tune forces against the solver |
| Kinematic body (you compute the position) | exact, frame-rate-independent movement for a competitive game | you own every collision; use `assets/kinematic_body.luau` |

Do not write a kinematic controller to get a faster walk speed. Do not bolt "anti-clip" rays onto a
Humanoid: it already collides.

Tuning a Humanoid: set `WalkSpeed`, and `JumpHeight` with `UseJumpPower = false` (height is the designer's
number; power depends on gravity). Server-set properties do not stop an exploiter who owns the character.

## Jump and acceleration maths

Design from height and time, then derive the rest:

```lua
local APEX_HEIGHT, TIME_TO_APEX = 4, 0.375 -- studs, seconds
local gravity = 2 * APEX_HEIGHT / TIME_TO_APEX ^ 2
local jumpSpeed = gravity * TIME_TO_APEX -- equals math.sqrt(2 * gravity * APEX_HEIGHT)
```

Integrate constant gravity exactly, or the apex changes with frame rate:

```lua
velocityY -= gravity * dt / 2
positionY += velocityY * dt
velocityY -= gravity * dt / 2
```

With this form a 4-stud jump peaked at 4.000 studs at 20, 30, 60 and 240 steps per second in the
kinematic test; plain `v -= g*dt; y += v*dt` loses height as `dt` grows.

- A different gravity while falling (1.5 to 2 times) makes jumps feel tighter; a softer one near the apex
  adds hang time. Apply the multiplier to `gravity`, keep the integration form.
- Ground acceleration: move velocity toward `wishDirection * speed` with `1 - math.exp(-rate * dt)`, with
  a higher rate when braking or reversing.
- Air control: accelerate only up to the target speed measured along the wish direction, so held momentum
  is kept but not amplified.
- Forgiveness: accept a jump for about 0.1 s after leaving a ledge (coyote time) and remember a jump press
  for about 0.1 s before landing (buffer). Store timestamps, not frame counts.
- Normalise diagonal input. Derive the wish direction from the camera's flattened look vector; guard the
  case of looking straight up or down.

## The kinematic body (`assets/kinematic_body.luau`)

A stack of spheres floating one step-height above the soles. Walls are handled by sweeps with a skin gap,
a restore pass using exact distances, and a centre-ray guard; floors, steps and slopes by a downward pad
cast. Its test file (`assets/kinematic_body_test.luau`) passed 22/22 checks in Studio 0.749: 360 wall
cases (thin and thick, straight and angled, 16 to 1000 studs/s, 20 to 240 steps/s) with no penetration,
62,500-step contact runs at 0 and 30,000 studs from the origin, 30 and 90 degree corners, primitive shapes,
overlapping starts, a wall moving into the body, stairs up to the step height at full speed, 30/45 degree
ramps walked and a 60 degree ramp refused, ledges, and jump apex.

In the same matrix the usual shortcuts failed: "one ray ahead of the centre" let the body into or through
the wall in 193 of 216 cases, collide-and-slide that stops exactly at contact (no skin) in 177 of 216, and
a one-sided skin crossed thin walls during long pushes.

Not covered, so test before relying on it: Terrain, meshes and unions (see collision fidelity in
`physics.md`; the body overlapped a concave union in about half the cases), other moving characters,
moving platforms that should carry the body.

Minimal driver, matching the loop the tests use:

```lua
local RunService = game:GetService("RunService")
local Kinematic = require(script.Parent.kinematic_body)

local GRAVITY, JUMP_SPEED = 196.2, 39.6
local body = Kinematic.body(0.85, 5.45) -- radius, total height; the position is the body's mid-height
local queries = Kinematic.queries({ character })
local position, velocity, grounded = root.Position, Vector3.zero, true

RunService.PreSimulation:Connect(function(frameDt)
	local dt = math.min(frameDt, 1 / 20)
	local wish = readWishVelocity() -- horizontal, studs per second
	if grounded and consumeJump() then
		velocity, grounded = Vector3.new(wish.X, JUMP_SPEED, wish.Z), false
	end
	if grounded then
		position, grounded = Kinematic.walk(position, wish * dt, body, queries)
		velocity = wish
	else
		velocity = Vector3.new(wish.X, velocity.Y - GRAVITY * dt / 2, wish.Z)
		position, velocity, grounded = Kinematic.fly(position, velocity, dt, body, queries)
		if not grounded then velocity -= Vector3.new(0, GRAVITY * dt / 2, 0) end
	end
	root.CFrame = CFrame.new(position) * facing()
end)
```

Around it you still have to: take the character out of engine simulation consistently (anchor the root, or
park the Humanoid and cancel gravity as the project already does), rebuild `queries` on respawn, replicate
the position to the server, and have the server judge it. `Kinematic.move` returns `false` as its third
value when it could not find a safe position; treat repeated failures as "stuck" and recover (respawn
point, last good position) instead of pushing on.

If the project has its own controller, do not swap it out unasked. Run the test matrix against it (the
test file has a `subject` table for that) and fix what fails.

## Camera and view model

- Camera code runs in `BindToRenderStep` after `Enum.RenderPriority.Camera`; set `CameraType = Scriptable`
  only when you replace the default camera completely.
- Third person: sphere-cast from the focus point to the desired camera position and stop short of the
  hit, so the camera cannot see through walls; smooth the distance going out, snap it coming in.
- First-person arms and weapons are client-only models positioned from the camera CFrame every render
  step, with `CanCollide`, `CanQuery` and `CanTouch` off and no shadows. They are never the source of a
  shot (see `combat.md`).
- A weapon poking through a wall is a rendering problem with no engine-level fix: pull the view model back
  when a short cast from the camera hits something, or lower the weapon. State which you chose.
- Field-of-view and sway effects scale with `dt` and with real speed, and must return exactly to rest.
- Recoil that moves the camera must not accumulate error: keep "player aim" and "recoil offset" separate
  and combine them each frame.
