--!strict
-- Regression matrix for a kinematic character body (kinematic_body.luau).
--
-- Run it in Roblox Studio's edit mode on a scratch place, never on a place you intend to save:
--   RobloxStudioBeta.exe --task RunScript --runScriptFile <this file> --outputFile out.log --quitAfterExecution
-- or paste it into the command bar. It builds its own geometry 900 studs up, prints one PASS/FAIL line per
-- check and ends with `KINEMATIC_TEST PASS n/n` or `KINEMATIC_TEST FAIL passed/total`.
--
-- The module source is embedded between the BEGIN/END markers because RunScript executes a single file.
-- After editing kinematic_body.luau, paste the new source between the markers again.

-- BEGIN kinematic_body.luau
local Kinematic = (function()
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
end)()
-- END kinematic_body.luau

-- Subject under test. To run the same matrix against your own controller, replace these three functions
-- with ones of the same shape (see kinematic_body.luau for the contracts).
local subject = { move = Kinematic.move, walk = Kinematic.walk, fly = Kinematic.fly }

local SKIN, STEP_HEIGHT, GRAVITY = Kinematic.SKIN, Kinematic.STEP_HEIGHT, 196.2
local passed, total = 0, 0
local function check(name: string, ok: boolean, detail: string)
	total += 1
	if ok then passed += 1 end
	print(string.format("%s %s | %s", if ok then "PASS" else "FAIL", name, detail))
end

local areaIndex = 0
local function newArea(x: number?): (Folder, Vector3)
	areaIndex += 1
	local folder = Instance.new("Folder")
	folder.Name = "KinematicTestArea" .. areaIndex
	folder.Parent = workspace
	return folder, Vector3.new(x or 0, 900, areaIndex * 1000)
end
local function part(name: string, size: Vector3, cf: CFrame, parent: Instance, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name, p.Anchored, p.Size, p.CFrame = name, true, size, cf
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	if shape then p.Shape = shape end
	p.Parent = parent
	return p
end
local function queriesFor(root: Instance)
	local q = Kinematic.queries({})
	q.ray.IncludeInstances = { root }
	q.overlap.IncludeInstances = { root }
	return q
end

local ball = { radius = 1, offsets = { Vector3.zero }, feet = STEP_HEIGHT + 1 }
local person = Kinematic.body(0.85, 5.45)
local RATES = { 240, 60, 20 }

-- Walls: every thickness, wall yaw, approach angle, speed and step rate; the body may never end up closer
-- than half the skin, let alone behind the face.
do
	local cases, failed, smallest = 0, 0, math.huge
	for _, thickness in { 0.05, 2 } do
		for _, yawDeg in { 0, 37 } do
			local folder, base = newArea(700)
			local wallCF = CFrame.new(base) * CFrame.Angles(0, math.rad(yawDeg), 0)
			part("Wall", Vector3.new(400, 30, thickness), wallCF, folder)
			local n = wallCF:VectorToWorldSpace(Vector3.new(0, 0, -1))
			local face = base + n * (thickness / 2)
			local q = queriesFor(folder)
			for _, body in { ball, person } do
				for _, angleDeg in { 0, 30, 60, 85, 89.5 } do
					local dir = CFrame.Angles(0, math.rad(angleDeg), 0):VectorToWorldSpace(-n)
					for _, speed in { 16, 100, 1000 } do
						for _, rate in RATES do
							local pos, worst = face + n * (body.radius + 5), math.huge
							for _ = 1, math.min(math.ceil(60 * rate / speed), 2000) do
								pos = subject.move(pos, dir * speed / rate, body, q)
								worst = math.min(worst, (pos - face):Dot(n) - body.radius)
							end
							cases += 1
							smallest = math.min(smallest, worst)
							if worst < SKIN / 2 then failed += 1 end
						end
					end
				end
			end
		end
	end
	check("walls", failed == 0, string.format("%d cases, %d failed, smallest gap %.4f", cases, failed, smallest))
end

-- Long pushes and wall-hugging far from the origin, where float32 positions are coarse.
for _, baseX in { 0, 30000 } do
	local folder, base = newArea(baseX)
	local wallCF = CFrame.new(base) * CFrame.Angles(0, math.rad(37), 0)
	part("Wall", Vector3.new(400, 30, 0.2), wallCF, folder)
	local n = wallCF:VectorToWorldSpace(Vector3.new(0, 0, -1))
	local along = n:Cross(Vector3.yAxis).Unit
	local face = base + n * 0.1
	local q = queriesFor(folder)
	local smallest = math.huge
	local function run(start: Vector3, into: number, sideways: number, stepLength: number, steps: number)
		local pos, sign = start, 1
		for _ = 1, steps do
			local lateral = (pos - face):Dot(along)
			if lateral > 100 then sign = -1 elseif lateral < -100 then sign = 1 end
			pos = subject.move(pos, (-n * into + along * (sign * sideways)) * stepLength, ball, q)
			smallest = math.min(smallest, (pos - face):Dot(n) - ball.radius)
		end
	end
	for _, angleDeg in { 30, 60, 85 } do
		local c, s = math.cos(math.rad(angleDeg)), math.sin(math.rad(angleDeg))
		run(face + n * (ball.radius + 0.5), c, s, 16 / 240, 6000)
		run(face + n * (ball.radius + 0.5), c, s, 1000 / 20, 1500)
	end
	run(face + n * (ball.radius + SKIN), 0, 1, 16 / 240, 40000)
	check("long_contact_at_x_" .. baseX, smallest >= SKIN / 2, string.format("smallest gap %.4f over 62,500 steps", smallest))
end

-- Corners: the body must stay inside the wedge and come to rest without jitter.
for _, alphaDeg in { 90, 30 } do
	local folder, apex = newArea(2000)
	local alpha = math.rad(alphaDeg)
	local d1, n1 = Vector3.new(1, 0, 0), Vector3.new(0, 0, -1)
	local d2, n2 = Vector3.new(math.cos(alpha), 0, -math.sin(alpha)), Vector3.new(math.sin(alpha), 0, math.cos(alpha))
	part("WallA", Vector3.new(300, 30, 2), CFrame.new(apex + d1 * 145 - n1), folder)
	part("WallB", Vector3.new(300, 30, 2), CFrame.fromMatrix(apex + d2 * 145 - n2, d2, Vector3.yAxis), folder)
	local q = queriesFor(folder)
	local cases, failed, worst, jitter = 0, 0, math.huge, 0
	for step = 0, 35 do
		local dir = Vector3.new(math.cos(step * math.pi / 18), 0, math.sin(step * math.pi / 18))
		for _, run in { { 16, 60 }, { 200, 20 }, { 16, 240 }, { 50, 30 } } do
			local steps = math.ceil(100 * run[2] / run[1])
			local pos, previous, gap, rest = apex + (d1 + d2).Unit * 6, apex, math.huge, 0
			for i = 1, steps do
				pos = subject.move(pos, dir * run[1] / run[2], ball, q)
				gap = math.min(gap, (pos - apex):Dot(n1) - ball.radius, (pos - apex):Dot(n2) - ball.radius)
				if i > steps - 5 then rest = math.max(rest, (pos - previous).Magnitude) end
				previous = pos
			end
			cases += 1
			worst = math.min(worst, gap)
			if gap < SKIN / 2 then failed += 1 end
			if (pos - apex).Magnitude < 12 then jitter = math.max(jitter, rest) end
		end
	end
	check("corner_" .. alphaDeg, failed == 0 and jitter < 0.01, string.format("%d cases, %d failed, smallest gap %.4f, jitter at rest %.5f", cases, failed, worst, jitter))
end

-- Other primitive shapes, with an exact overlap query after every step.
do
	local folder, base = newArea(3500)
	local wedge = Instance.new("WedgePart")
	wedge.Name, wedge.Anchored, wedge.Size, wedge.CFrame = "Wedge", true, Vector3.new(6, 6, 6), CFrame.new(base)
	wedge.Parent = folder
	part("Cylinder", Vector3.new(10, 4, 4), CFrame.new(base + Vector3.new(60, 0, 0)) * CFrame.Angles(0, 0, math.pi / 2), folder, Enum.PartType.Cylinder)
	part("Ball", Vector3.new(6, 6, 6), CFrame.new(base + Vector3.new(120, 0, 0)), folder, Enum.PartType.Ball)
	part("Tilted", Vector3.new(8, 10, 1), CFrame.new(base + Vector3.new(180, 0, 0)) * CFrame.Angles(math.rad(20), math.rad(33), 0), folder)
	part("Post", Vector3.new(0.4, 10, 0.4), CFrame.new(base + Vector3.new(240, 0, 0)) * CFrame.Angles(0, math.rad(45), 0), folder)
	local q = queriesFor(folder)
	local proxy = part("Proxy", Vector3.one * (ball.radius - 0.005) * 2, CFrame.new(base), workspace, Enum.PartType.Ball)
	proxy.CanCollide, proxy.CanQuery = false, false
	local cases, failed = 0, 0
	for index = 0, 4 do
		for _, from in { Vector3.new(0, 0, -1), Vector3.new(0, 0, 1), Vector3.new(1, 0, 0), Vector3.new(-1, 0, 0), Vector3.new(-1, 0, -1).Unit } do
			local side = from:Cross(Vector3.yAxis)
			for _, lateral in { 0, 0.7, 1.9, 2.9 } do
				for _, run in { { 16, 60 }, { 300, 60 }, { 300, 20 } } do
					local pos, bad = base + Vector3.new(index * 60, 0, 0) + from * 14 + side * lateral, false
					for _ = 1, math.ceil(30 * run[2] / run[1]) do
						pos = subject.move(pos, -from * run[1] / run[2], ball, q)
						proxy.CFrame = CFrame.new(pos)
						if #workspace:GetPartsInPart(proxy, q.overlap) > 0 then bad = true end
					end
					cases += 1
					if bad then failed += 1 end
				end
			end
		end
	end
	proxy:Destroy()
	check("shapes", failed == 0, string.format("%d cases against wedge, cylinder, ball, tilted wall and thin post, %d overlapped", cases, failed))
end

-- Bad starting states, geometry that moves into the body, and the ignore list.
do
	local folder, base = newArea(5000)
	local wall = part("Wall", Vector3.new(100, 30, 2), CFrame.new(base + Vector3.new(0, 0, 1)), folder)
	local q = queriesFor(folder)
	local shallow, _, okShallow = subject.move(base + Vector3.new(0, 0, -(ball.radius - 0.3)), Vector3.new(0, 0, 0.1), ball, q)
	local gap = -(shallow.Z - base.Z) - ball.radius
	check("start_overlapping", okShallow and gap >= SKIN / 2, string.format("0.3 studs inside a wall face: ok=%s, gap afterwards %.4f", tostring(okShallow), gap))
	local inside = base + Vector3.new(0, 0, 0.5)
	local stuck, _, okInside = subject.move(inside, Vector3.new(0, 0, 0.1), ball, q)
	check("start_inside", not okInside and (stuck - inside).Magnitude < 1e-3, string.format("centre inside a wall: ok=%s (must be false), moved %.4f", tostring(okInside), (stuck - inside).Magnitude))
	local pos, rejected = base + Vector3.new(0, 0, -(ball.radius + SKIN)), 0
	for i = 1, 40 do
		wall.CFrame = CFrame.new(base + Vector3.new(0, 0, 1 - 0.5 * i))
		local ok
		pos, _, ok = subject.move(pos, Vector3.zero, ball, q)
		if not ok then rejected += 1 end
	end
	gap = -20 - (pos.Z - base.Z) - ball.radius
	check("pushed_by_moving_wall", rejected == 0 and gap >= SKIN / 2, string.format("wall advancing 0.5 studs per step for 40 steps: gap %.4f, rejected steps %d", gap, rejected))
	local ghostFolder = Instance.new("Folder")
	ghostFolder.Name = "KinematicTestIgnored"
	ghostFolder.Parent = workspace
	part("Ghost", Vector3.new(100, 30, 2), CFrame.new(base + Vector3.new(0, 0, 201)), ghostFolder)
	local q2 = Kinematic.queries({ ghostFolder, folder })
	local through = base + Vector3.new(0, 0, 190)
	for _ = 1, 60 do through = subject.move(through, Vector3.new(0, 0, 0.5), ball, q2) end
	ghostFolder:Destroy()
	check("ignore_list", through.Z - base.Z > 215, string.format("a part in the ignore list does not block: z %.1f after walking 30 studs from 190", through.Z - base.Z))
end

-- Ground layer. Gravity is integrated exactly for constant acceleration (half before the move, half after).
local function simulate(q, start: Vector3, wish: Vector3, rate: number, seconds: number, onStep: ((number, Vector3, boolean) -> ())?, launch: Vector3?): (Vector3, boolean)
	local dt = 1 / rate
	local pos, grounded, velocity = start, launch == nil, launch or Vector3.zero
	for i = 1, math.round(seconds * rate) do
		if grounded then
			pos, grounded = subject.walk(pos, wish * dt, person, q)
			velocity = wish
		else
			velocity = Vector3.new(wish.X, velocity.Y - GRAVITY * dt / 2, wish.Z)
			pos, velocity, grounded = subject.fly(pos, velocity, dt, person, q)
			if not grounded then velocity -= Vector3.new(0, GRAVITY * dt / 2, 0) end
		end
		if onStep then onStep(i, pos, grounded) end
	end
	return pos, grounded
end
local function soles(pos: Vector3, base: Vector3): number
	return pos.Y - base.Y - person.feet
end

do
	local folder, base = newArea(6000)
	local wallCF = CFrame.new(base) * CFrame.Angles(0, math.rad(37), 0)
	part("Wall", Vector3.new(400, 30, 0.2), wallCF, folder)
	part("Floor", Vector3.new(400, 1, 400), CFrame.new(base + Vector3.new(0, -person.feet - 0.5, 0)), folder)
	local n = wallCF:VectorToWorldSpace(Vector3.new(0, 0, -1))
	local face = base + n * 0.1
	local q = queriesFor(folder)
	local cases, failed, smallest = 0, 0, math.huge
	for _, angleDeg in { 0, 30, 60, 85 } do
		local dir = CFrame.Angles(0, math.rad(angleDeg), 0):VectorToWorldSpace(-n)
		for _, speed in { 16, 100, 1000 } do
			for _, rate in RATES do
				local pos, grounded, worst = face + n * (person.radius + 5), true, math.huge
				for _ = 1, math.min(math.ceil(60 * rate / speed), 2000) do
					pos, grounded = subject.walk(pos, dir * speed / rate, person, q)
					worst = math.min(worst, (pos - face):Dot(n) - person.radius)
				end
				cases += 1
				smallest = math.min(smallest, worst)
				if worst < SKIN / 2 or not grounded then failed += 1 end
			end
		end
	end
	check("walking_into_walls", failed == 0, string.format("%d cases, %d failed, smallest gap %.4f", cases, failed, smallest))
end

for _, rise in { 0.5, 1.0, 1.2, 1.3, 1.5, 2.0 } do
	local folder, base = newArea(8000)
	part("Floor", Vector3.new(60, 1, 20), CFrame.new(base + Vector3.new(0, -0.5, 0)), folder)
	for i = 1, 6 do
		part("Step" .. i, Vector3.new(40, rise * i, 20), CFrame.new(base + Vector3.new(i * 2 + 20, rise * i / 2, 0)), folder)
	end
	local q = queriesFor(folder)
	local climbable = rise <= STEP_HEIGHT
	local ok, notes = true, {}
	for _, rate in RATES do
		local airborne = 0
		local function count(_, _, grounded) if not grounded then airborne += 1 end end
		local up = simulate(q, base + Vector3.new(-10, person.feet, 0), Vector3.new(16, 0, 0), rate, 2.5, count)
		local upAir = airborne
		if climbable then
			airborne = 0
			local down = simulate(q, up, Vector3.new(-16, 0, 0), rate, 2.5, count)
			ok = ok and math.abs(up.X - base.X - 30) < 0.3 and math.abs(soles(up, base) - rise * 6) < 0.02 and upAir == 0
				and math.abs(down.X - base.X + 10) < 0.3 and math.abs(soles(down, base)) < 0.02 and airborne == 0
			table.insert(notes, string.format("%d/s: up x=%.2f soles=%.2f airborne=%d, down x=%.2f soles=%.2f airborne=%d", rate, up.X - base.X, soles(up, base), upAir, down.X - base.X, soles(down, base), airborne))
		else
			ok = ok and up.X - base.X < 2 and math.abs(soles(up, base)) < 0.02 and upAir == 0
			table.insert(notes, string.format("%d/s: stopped at x=%.2f (riser at 2.0) soles=%.2f", rate, up.X - base.X, soles(up, base)))
		end
	end
	check(string.format("stairs_rise_%.1f_%s", rise, if climbable then "climbed_at_full_speed" else "blocked"), ok, table.concat(notes, "; "))
end

for _, slopeDeg in { 30, 45, 60 } do
	local folder, base = newArea(8000)
	part("Floor", Vector3.new(120, 1, 120), CFrame.new(base + Vector3.new(0, -0.5, 0)), folder)
	local rampCF = CFrame.new(base + Vector3.new(10, 0, 0)) * CFrame.Angles(0, 0, math.rad(slopeDeg)) * CFrame.new(40, -0.5, 0)
	part("Ramp", Vector3.new(80, 1, 120), rampCF, folder)
	local q = queriesFor(folder)
	local walkable = math.rad(slopeDeg) <= Kinematic.MAX_SLOPE
	local ok, notes = true, {}
	for _, rate in RATES do
		local airborne = 0
		local function count(_, _, grounded) if not grounded then airborne += 1 end end
		local start = base + Vector3.new(0, person.feet, 0)
		local up = simulate(q, start, Vector3.new(16, 0, 0), rate, 2, count)
		local upAir = airborne
		if walkable then
			airborne = 0
			local down = simulate(q, up, Vector3.new(-16, 0, 0), rate, 2, count)
			local surface = (up.X - base.X - 10) * math.tan(math.rad(slopeDeg))
			ok = ok and math.abs(up.X - base.X - 32) < 0.3 and math.abs(soles(up, base) - surface) < 0.05 and upAir == 0
				and math.abs(down.X - base.X) < 0.3 and math.abs(soles(down, base)) < 0.02 and airborne == 0
			table.insert(notes, string.format("%d/s: up x=%.2f soles=%.2f (surface %.2f) airborne=%d, down x=%.2f airborne=%d", rate, up.X - base.X, soles(up, base), surface, upAir, down.X - base.X, airborne))
		else
			local diagonal = simulate(q, start, Vector3.new(1, 0, 1).Unit * 16, rate, 2, count)
			ok = ok and up.X - base.X < 10.5 and soles(up, base) < 0.05 and diagonal.X - base.X < 10.5 and soles(diagonal, base) < 0.05
				and diagonal.Z - base.Z > 18 and airborne == 0
			table.insert(notes, string.format("%d/s: head-on stops at x=%.2f soles=%.2f; diagonal ends x=%.2f z=%.2f (free 22.63) soles=%.2f airborne=%d", rate, up.X - base.X, soles(up, base), diagonal.X - base.X, diagonal.Z - base.Z, soles(diagonal, base), airborne))
		end
	end
	check(string.format("ramp_%d_degrees_%s", slopeDeg, if walkable then "walked_at_full_speed" else "blocked"), ok, table.concat(notes, "; "))
end

do
	local folder, base = newArea(8000)
	part("Ledge", Vector3.new(20, 1, 20), CFrame.new(base + Vector3.new(0, -0.5, 0)), folder)
	part("Lower", Vector3.new(60, 1, 20), CFrame.new(base + Vector3.new(30, -8.5, 0)), folder)
	local q = queriesFor(folder)
	local ok, notes = true, {}
	for _, rate in RATES do
		local leftAt: number? = nil
		local pos, grounded = simulate(q, base + Vector3.new(0, person.feet, 0), Vector3.new(16, 0, 0), rate, 2, function(_, p, g)
			if not g and not leftAt then leftAt = p.X - base.X end
		end)
		local left = leftAt or -1
		ok = ok and left > 10.4 and left < 10.6 + 16 / rate and grounded and math.abs(soles(pos, base) + 8) < 0.02
		table.insert(notes, string.format("%d/s: left the ground at x=%.2f (edge 10.0), landed with soles at %.3f", rate, left, soles(pos, base)))
	end
	check("ledge_fall", ok, table.concat(notes, "; "))
end

do
	local folder, base = newArea(8000)
	part("Floor", Vector3.new(60, 1, 20), CFrame.new(base + Vector3.new(0, -0.5, 0)), folder)
	part("Platform", Vector3.new(20, 3, 20), CFrame.new(base + Vector3.new(13, 1.5, 0)), folder)
	part("Ceiling", Vector3.new(10, 1, 20), CFrame.new(base + Vector3.new(-20, person.feet * 2 + 2 + 0.5, 0)), folder)
	local q = queriesFor(folder)
	local jumpSpeed = math.sqrt(2 * GRAVITY * 4)
	local ok, notes = true, {}
	for _, rate in { 240, 60, 30, 20 } do
		local apex = 0
		local pos, grounded = simulate(q, base + Vector3.new(0, person.feet, 0), Vector3.new(16, 0, 0), rate, 1, function(_, p)
			apex = math.max(apex, soles(p, base))
		end, Vector3.new(16, jumpSpeed, 0))
		local capped = 0
		local under, underGrounded = simulate(q, base + Vector3.new(-20, person.feet, 0), Vector3.zero, rate, 1, function(_, p)
			capped = math.max(capped, soles(p, base))
		end, Vector3.new(0, jumpSpeed, 0))
		ok = ok and apex <= 4.001 and apex >= 4 - GRAVITY / (8 * rate * rate) - 0.01 and grounded and math.abs(soles(pos, base) - 3) < 0.02
			and capped <= 2 and capped > 1.9 and underGrounded and math.abs(soles(under, base)) < 0.02
		table.insert(notes, string.format("%d/s: apex %.3f, landed on the platform at soles=%.3f; under a ceiling 2.0 above the head the jump stops at %.3f", rate, apex, soles(pos, base), capped))
	end
	check("jump_apex_4_studs", ok, table.concat(notes, "; "))
end

do
	local folder, base = newArea(5500)
	part("Wall", Vector3.new(100, 30, 2), CFrame.new(base + Vector3.new(0, 0, 1)), folder)
	part("Floor", Vector3.new(100, 1, 100), CFrame.new(base + Vector3.new(0, -person.feet - 0.5, 0)), folder)
	local q = queriesFor(folder)
	local pos = base + Vector3.new(0, 0, -(person.radius + SKIN))
	local started = os.clock()
	for _ = 1, 5000 do pos = subject.walk(pos, Vector3.new(0.05, 0, 0.05), person, q) end
	print(string.format("INFO cost of one grounded step pressed against a wall: %.0f microseconds", (os.clock() - started) / 5000 * 1e6))
end

for _, child in workspace:GetChildren() do
	if child.Name:match("^KinematicTestArea") then child:Destroy() end
end
print(string.format("KINEMATIC_TEST %s %d/%d", if passed == total then "PASS" else "FAIL", passed, total))
print("PROBE_DONE")
