--!strict
-- Kinematic character body: a stack of spheres that floats STEP_HEIGHT above its soles.
--
-- The engine does not collide for a body you position yourself, so every wall is only as solid as these
-- functions make it. Three layers keep the body out of geometry:
--   1. every move is a sweep that stops SKIN short of what it meets and slides along it;
--   2. after the move, exact distances to nearby parts restore the SKIN (float drift, moving geometry);
--   3. a ray along each sphere centre's path refuses any move that would cross a surface.
--
-- Checked in Roblox Studio 0.749 with kinematic_body_test.luau (walls, corners, primitive shapes, stairs,
-- ramps, ledges, jumps, 20 to 240 steps per second, up to 30,000 studs from the origin).
-- Not checked: Terrain (restoreSkin skips it), meshes and unions (their collision shape follows
-- CollisionFidelity, see references/physics.md), other moving characters.

local Kinematic = {}

local SKIN = 0.03 -- studs kept between the body and the world
local TOLERANCE = 0.005 -- skin error left alone; must stay above float32 noise at your world coordinates
local MAX_BUMPS = 4 -- surfaces handled in one move
local MIN_MOVE = 1e-4
local MAX_SLOPE = math.rad(50) -- steeper surfaces are walls, not floors
local MAX_SLOPE_COS = math.cos(MAX_SLOPE)
local MAX_SLOPE_TAN = math.tan(MAX_SLOPE)
local STEP_HEIGHT = 1.25 -- tallest flat-topped step climbed or descended without leaving the ground
local LANDING_REACH = 0.05 -- how close the soles must be to a floor to land on it
local MAX_STRIDE = 0.9 * STEP_HEIGHT / MAX_SLOPE_TAN -- longest walk sub-move; a walkable slope cannot reach the spheres within it

Kinematic.SKIN = SKIN
Kinematic.STEP_HEIGHT = STEP_HEIGHT
Kinematic.MAX_SLOPE = MAX_SLOPE

-- offsets[1] is the lowest sphere; its bottom sits STEP_HEIGHT above the soles, so anything lower than a
-- step passes under the spheres and is handled by findGround instead.
export type Body = { radius: number, offsets: { Vector3 }, feet: number }
export type Queries = { ray: RaycastParams, overlap: OverlapParams }

-- A body `height` studs tall whose origin is at mid-height.
function Kinematic.body(radius: number, height: number): Body
	local feet = height / 2
	local low = STEP_HEIGHT + radius - feet
	local high = math.max(low, feet - radius)
	local count = math.max(1, math.ceil((high - low) / (radius * 1.5)) + 1)
	local offsets = table.create(count)
	for i = 1, count do
		offsets[i] = Vector3.new(0, if count == 1 then low else low + (high - low) * (i - 1) / (count - 1), 0)
	end
	return { radius = radius, offsets = offsets, feet = feet }
end

-- Query settings shared by every cast. `ignore` must hold the character itself and anything else that is
-- not world geometry (view model, effects, other players if they should not block).
function Kinematic.queries(ignore: { Instance }, collisionGroup: string?): Queries
	local ray = RaycastParams.new()
	ray.ExcludeInstances = ignore
	ray.RespectCanCollide = true
	local overlap = OverlapParams.new()
	overlap.ExcludeInstances = ignore
	overlap.RespectCanCollide = true
	if collisionGroup then
		ray.CollisionGroup = collisionGroup
		overlap.CollisionGroup = collisionGroup
	end
	return { ray = ray, overlap = overlap }
end

local function clipToPlane(v: Vector3, normal: Vector3): Vector3
	local into = v:Dot(normal)
	return if into < 0 then v - normal * into else v
end
Kinematic.clipToPlane = clipToPlane

-- Leftover motion after touching `planes`: slide on the newest plane, follow the crease between two
-- planes, stop when wedged between three.
local function resolveRemaining(remaining: Vector3, planes: { Vector3 }): Vector3
	local latest = planes[#planes]
	local v = clipToPlane(remaining, latest)
	for i = 1, #planes - 1 do
		local earlier = planes[i]
		if v:Dot(earlier) < -1e-5 then
			local crease = latest:Cross(earlier)
			if crease.Magnitude < 1e-4 then return Vector3.zero end
			crease = crease.Unit
			v = crease * remaining:Dot(crease)
			for _, plane in planes do
				if v:Dot(plane) < -1e-5 then return Vector3.zero end
			end
			break
		end
	end
	return v
end

local function sweep(pos: Vector3, body: Body, delta: Vector3, q: Queries): RaycastResult?
	local best: RaycastResult? = nil
	for _, offset in body.offsets do
		local hit = workspace:Spherecast(pos + offset, body.radius, delta, q.ray)
		if hit and (not best or hit.Distance < best.Distance) then best = hit end
	end
	return best
end

-- A sphere centre must never cross a surface, even when a sweep was blind to it (a shape cast ignores
-- every part it already touches).
local function centreBlocked(pos: Vector3, body: Body, segment: Vector3, q: Queries): boolean
	for _, offset in body.offsets do
		if workspace:Raycast(pos + offset, segment, q.ray) then return true end
	end
	return false
end

-- How far the body may travel along `dir` before it is SKIN away from the first surface. Also returns
-- the hit, and a corrected start position when the body was already closer than SKIN.
local function reachAlong(pos: Vector3, dir: Vector3, length: number, body: Body, q: Queries): (number, RaycastResult?, Vector3)
	local hit = sweep(pos, body, dir * (length + SKIN), q)
	if not hit then return length, nil, pos end
	local approach = -dir:Dot(hit.Normal) -- cosine between the travel direction and the surface normal
	local travel = if approach > 1e-3 then hit.Distance - SKIN / approach else 0
	if travel < 0 then
		-- Closer than SKIN already. Stopping at zero would let rounding creep the body into the surface
		-- over many steps, so back straight out instead.
		pos += hit.Normal * math.min(-travel * approach, SKIN)
		travel = 0
	end
	return math.min(travel, length), hit, pos
end

-- Sweeps the body along `delta`, sliding along what it meets. With `upright`, every surface deflects the
-- motion sideways only, as a vertical wall would, so pushing into a slope or an edge never lifts the body.
local function slide(pos: Vector3, delta: Vector3, body: Body, q: Queries, upright: boolean?): (Vector3, { Vector3 })
	local planes: { Vector3 } = {}
	local remaining = delta
	for _ = 1, MAX_BUMPS do
		local length = remaining.Magnitude
		if length < MIN_MOVE then break end
		local dir = remaining / length
		local travel, hit, corrected = reachAlong(pos, dir, length, body, q)
		pos = corrected
		if travel > 0 then
			if centreBlocked(pos, body, dir * travel, q) then break end
			pos += dir * travel
		end
		if not hit then break end
		local normal = hit.Normal
		if upright then
			local flat = Vector3.new(normal.X, 0, normal.Z)
			if flat.Magnitude > 1e-3 then normal = flat.Unit end
		end
		table.insert(planes, normal)
		remaining = resolveRemaining(dir * (length - travel), planes)
	end
	return pos, planes
end

-- Exact distances to nearby parts; pushes the body out until every sphere is SKIN away again.
-- Returns false when it cannot: a centre is inside a part, or the push would cross a surface.
function Kinematic.restoreSkin(pos: Vector3, body: Body, q: Queries): (Vector3, boolean)
	local reach = body.radius + SKIN
	for _ = 1, 8 do
		local moved = false
		for _, offset in body.offsets do
			for _, other in workspace:GetPartBoundsInRadius(pos + offset, reach, q.overlap) do
				if other:IsA("Terrain") then continue end
				local centre = pos + offset
				local away = centre - other:GetClosestPointOnSurface(centre)
				local distance = away.Magnitude
				if distance < 1e-3 then return pos, false end -- the query point comes back unchanged when it is inside
				if distance < reach - TOLERANCE then
					local push = away / distance * (reach - distance)
					if push.Magnitude > SKIN and centreBlocked(pos, body, push, q) then return pos, false end
					pos += push
					moved = true
				end
			end
		end
		if not moved then return pos, true end
	end
	return pos, false
end

-- One guarded move in any direction. Returns the new position, the contact normals and whether the result
-- can be trusted; on false the position returned is the one passed in.
function Kinematic.move(pos: Vector3, delta: Vector3, body: Body, q: Queries, upright: boolean?): (Vector3, { Vector3 }, boolean)
	local target, planes = slide(pos, delta, body, q, upright)
	local restored, ok = Kinematic.restoreSkin(target, body, q)
	if not ok then return pos, planes, false end
	return restored, planes, true
end

-- Straight travel that stops at the first surface, without sliding. Used for vertical placement.
local function advance(pos: Vector3, delta: Vector3, body: Body, q: Queries): Vector3
	local length = delta.Magnitude
	if length < MIN_MOVE then return pos end
	local dir = delta / length
	local travel, _, corrected = reachAlong(pos, dir, length, body, q)
	if travel > 0 and not centreBlocked(corrected, body, dir * travel, q) then corrected += dir * travel end
	return corrected
end

-- Looks for a floor from just under the lowest sphere down to `reach` below the soles, with a flat pad
-- cast from inside that sphere (a box cast reports face normals; a sphere cast reports the tilted contact
-- normal on every edge). Returns the floor height and whether it is sloped, or nil plus the surface normal
-- when what is there is too steep to stand on.
function Kinematic.findGround(pos: Vector3, body: Body, reach: number, q: Queries): (number?, Vector3?, boolean)
	local start = pos + body.offsets[1]
	local pad = Vector3.new(body.radius * 1.2, 0.1, body.radius * 1.2)
	local down = Vector3.new(0, -(body.radius + STEP_HEIGHT + reach - 0.05), 0)
	local hit = workspace:Blockcast(CFrame.new(start), pad, down, q.ray)
	if not hit then return nil, nil, false end
	if hit.Normal.Y < MAX_SLOPE_COS then return nil, hit.Normal, false end
	local height = start.Y - 0.05 - hit.Distance
	local sloped = hit.Normal.Y < 0.999
	if sloped then
		-- On a slope the pad touches with its uphill edge; the surface under the centre is the real floor.
		local centre = workspace:Raycast(start, down - Vector3.new(0, 0.05, 0), q.ray)
		if centre and centre.Normal.Y >= MAX_SLOPE_COS then height = centre.Position.Y end
	end
	return height, nil, sloped
end

-- Puts the soles on a floor at `height`. Returns nil when there is no headroom to stand there.
local function standOn(pos: Vector3, height: number, body: Body, q: Queries): Vector3?
	local standing = advance(pos, Vector3.new(0, height + body.feet - pos.Y, 0), body, q)
	return if standing.Y >= height + body.feet - 0.05 then standing else nil
end

-- One horizontal stride of a grounded body. Every contact is a wall here: a stride is too short for a
-- walkable slope to reach the spheres, so whatever they touch is taller than a step.
local function stride(pos: Vector3, horizontal: Vector3, body: Body, q: Queries): (Vector3, boolean)
	-- Far enough down to keep contact on the steepest walkable slope.
	local reach = STEP_HEIGHT + horizontal.Magnitude * MAX_SLOPE_TAN
	local target = Kinematic.move(pos, horizontal, body, q, true)
	local height, steep, sloped = Kinematic.findGround(target, body, reach, q)
	if steep then
		-- The feet would end on something too steep: treat it as a wall and follow its base.
		local flat = Vector3.new(steep.X, 0, steep.Z)
		if flat.Magnitude > 1e-3 then
			target = Kinematic.move(pos, clipToPlane(horizontal, flat.Unit), body, q, true)
			height, steep, sloped = Kinematic.findGround(target, body, reach, q)
		end
		if steep then return pos, true end
	end
	if not height then return target, false end -- walked off a ledge
	if not sloped and height - (pos.Y - body.feet) > STEP_HEIGHT + 0.01 then return pos, true end -- step too tall
	local standing = standOn(target, height, body, q)
	if not standing then return pos, true end
	return standing, true
end

-- Horizontal move of a grounded body: `horizontal` is this step's displacement. Follows floors up and down
-- steps and walkable slopes at full speed. Returns the position and whether the body is still grounded.
function Kinematic.walk(pos: Vector3, horizontal: Vector3, body: Body, q: Queries): (Vector3, boolean)
	local strides = math.max(1, math.ceil(horizontal.Magnitude / MAX_STRIDE))
	for i = 1, strides do
		local grounded
		pos, grounded = stride(pos, horizontal / strides, body, q)
		if not grounded then
			-- Left the ground part-way: finish the step as a plain move so no distance is lost.
			return (Kinematic.move(pos, horizontal * ((strides - i) / strides), body, q)), false
		end
	end
	return pos, true
end

-- Airborne move for one step of `dt` seconds. The caller integrates gravity into `velocity`. Returns the
-- position, the velocity with blocked components removed, and whether the body landed on walkable ground.
function Kinematic.fly(pos: Vector3, velocity: Vector3, dt: number, body: Body, q: Queries): (Vector3, Vector3, boolean)
	local target, planes = Kinematic.move(pos, velocity * dt, body, q)
	for _, normal in planes do
		velocity = clipToPlane(velocity, normal)
	end
	if velocity.Y <= 0 then
		local height = Kinematic.findGround(target, body, LANDING_REACH, q)
		local standing = if height then standOn(target, height, body, q) else nil
		if standing then return standing, velocity * Vector3.new(1, 0, 1), true end
	end
	return target, velocity, false
end

return Kinematic
