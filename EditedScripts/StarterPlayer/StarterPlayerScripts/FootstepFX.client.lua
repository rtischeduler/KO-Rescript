local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local RANGE = 260
local MAX_STEPS_PER_FRAME = 6
local RING = 8
local POOL = 14
local DUST_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local LOCAL_RAYS = 3
local OTHER_RAYS = 1

--[[LOGIC_BEGIN]]
local function newFoot(size)
	return { size = size, gap = nil, armed = true, peak = 0, down = 0, lastStep = -10 }
end

-- gap: clearance between the lowest point of the foot and the ground
-- hspeed: horizontal foot speed in studs/s
-- returns event ("step" | "scuff" | nil), intensity, frac (0..1 position of the contact inside the frame), dragging
local function updateFoot(f, gap, hspeed, t, dt)
	dt = math.max(dt, 1 / 240)
	local S = f.size
	local enter = math.max(0.3, S * 0.07)
	local minLift = math.max(0.12, S * 0.03)
	local rearm = enter + minLift
	local dragging = gap <= enter * 2.2 and hspeed >= S * 1.6
	local prev = f.gap
	f.gap = gap
	if prev == nil then
		f.armed = gap >= rearm
		f.peak = gap
		f.down = 0
		return nil, 0, 0, dragging
	end
	local vel = (gap - prev) / dt
	f.down = math.max(-vel, f.down * math.max(0, 1 - dt * 10))
	local event, intensity, frac = nil, 0, 0
	if f.armed then
		f.peak = math.max(f.peak, gap)
		if prev > enter and gap <= enter then
			local impact, lift = f.down, f.peak - enter
			if t - f.lastStep >= 0.12 then
				if impact >= S * 1.2 then
					event = "step"
					intensity = math.clamp(0.55 + impact / (S * 7) + lift / (S * 2) * 0.35, 0.55, 1.6)
				elseif impact >= S * 0.35 and lift >= minLift then
					event = "scuff"
					intensity = math.clamp(0.3 + impact / (S * 10), 0.3, 0.7)
				end
			end
			frac = (prev - enter) / math.max(prev - gap, 1e-4)
			if event then f.lastStep = t end
			f.armed = false
			f.peak = gap
		end
	else
		f.peak = gap
		if gap >= rearm then f.armed = true end
	end
	return event, intensity, frac, dragging
end
--[[LOGIC_END]]

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude
params.RespectCanCollide = true
local excluded = {}

local function refreshExcluded()
	params.FilterDescendantsInstances = excluded
end

local function exclude(inst)
	if inst and not table.find(excluded, inst) then
		table.insert(excluded, inst)
		refreshExcluded()
	end
end

local terrain = Workspace.Terrain
local pool, poolIndex = {}, 0

local function makeSlot()
	local slot = {}
	for i = 1, RING do
		local att = Instance.new("Attachment")
		att.Parent = terrain
		local e = Instance.new("ParticleEmitter")
		e.Enabled = false
		e.Rate = 0
		e.Texture = DUST_TEXTURE
		e.Rotation = NumberRange.new(0, 360)
		e.RotSpeed = NumberRange.new(-60, 60)
		e.LightEmission = 0
		e.WindAffectsDrag = true
		e.Parent = att
		slot[i] = { att = att, emitter = e }
	end
	return slot
end

local WHITE, GREY = Color3.new(1, 1, 1), Color3.fromRGB(128, 128, 128)

-- radial smoke that fans out flat along the ground; bias (unit Vector3) makes a trailing puff instead of a full ring
local function burst(pos, normal, color, k, intensity, bias)
	poolIndex = poolIndex % POOL + 1
	local slot = pool[poolIndex]
	if not slot then
		slot = makeSlot()
		pool[poolIndex] = slot
	end
	local axis = math.abs(normal.Y) > 0.9 and Vector3.xAxis or Vector3.yAxis
	local tx = normal:Cross(axis).Unit
	local tz = normal:Cross(tx)
	local base = pos + normal * 0.15
	local speed = 9 * k * (0.7 + 0.5 * intensity)
	local sizeA, sizeB = 0.7 * k * (0.7 + 0.3 * intensity), 3 * k * (0.8 + 0.4 * intensity)
	local c0, c1 = color:Lerp(WHITE, 0.1), color:Lerp(GREY, 0.3)
	local count = math.max(1, math.floor(2 + 2 * intensity + 0.5))
	local used = bias and 3 or RING
	local start = math.random() * math.tau
	local biasAngle = bias and math.atan2(bias:Dot(tz), bias:Dot(tx)) or 0
	for i = 1, RING do
		local item = slot[i]
		if i > used then
			continue
		end
		local a
		if bias then
			a = biasAngle + (i - 2) * 0.55
		else
			a = start + (i - 1) / RING * math.tau
		end
		local dir = (tx * math.cos(a) + tz * math.sin(a)) + normal * 0.1
		item.att.WorldCFrame = CFrame.lookAt(base, base + dir) * CFrame.Angles(-math.pi / 2, 0, 0)
		local e = item.emitter
		e.Color = ColorSequence.new(c0, c1)
		e.Lifetime = NumberRange.new(0.55, 1.0)
		e.Speed = NumberRange.new(speed * 0.6, speed * 1.1)
		e.SpreadAngle = Vector2.new(18, 18)
		e.Drag = 5
		e.Acceleration = Vector3.new(0, 2.5, 0)
		e.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, sizeA),
			NumberSequenceKeypoint.new(1, sizeB),
		})
		e.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(0.6, 0.7),
			NumberSequenceKeypoint.new(1, 1),
		})
		e:Emit(bias and 1 or count)
	end
end

local function groundColor(hit)
	local inst = hit.Instance
	local color
	if inst:IsA("Terrain") then
		color = terrain:GetMaterialColor(hit.Material)
	else
		color = inst.Color
	end
	return color
end

local function cast(x, y, z, up, len)
	local origin = Vector3.new(x, y + up, z)
	local dir = Vector3.new(0, -len, 0)
	local result = Workspace:Raycast(origin, dir, params)
	for _ = 1, 3 do
		if not result then break end
		local m = result.Instance:FindFirstAncestorOfClass("Model")
		if m and m:FindFirstChildOfClass("Humanoid") then
			exclude(m)
			result = Workspace:Raycast(origin, dir, params)
		else
			break
		end
	end
	return result
end

local function footSide(name)
	local n = (name:lower():gsub("[%s_%-%.%d]+", ""))
	if n == "lfoot" or n == "leftfoot" then return "L" end
	if n == "rfoot" or n == "rightfoot" then return "R" end
	return nil
end

local function legSide(name)
	local n = (name:lower():gsub("[%s_%-%.%d]+", ""))
	if n == "lleg" or n == "leftleg" then return "L" end
	if n == "rleg" or n == "rightleg" then return "R" end
	return nil
end

local trackers = {}

local function addFoot(tracker, part, side)
	if tracker.feet[part] then return end
	local s = part.Size
	local size = math.clamp((s.X * s.Y * s.Z) ^ (1 / 3), 1, 40)
	tracker.feet[part] = {
		part = part,
		side = side,
		state = newFoot(size),
		k = math.clamp(size / 5, 0.5, 6),
		t = nil,
		prev = nil,
		lastDrag = 0,
	}
end

local function scan(tracker)
	local found = false
	for _, d in tracker.char:GetDescendants() do
		if d:IsA("BasePart") then
			local side = footSide(d.Name)
			if side then
				addFoot(tracker, d, side)
				found = true
			end
		end
	end
	if not found then
		for _, d in tracker.char:GetDescendants() do
			if d:IsA("BasePart") then
				local side = legSide(d.Name)
				if side then addFoot(tracker, d, side) end
			end
		end
	end
end

local function register(player, char)
	if trackers[char] then return end
	exclude(char)
	local tracker = { char = char, feet = {}, isLocal = player == Players.LocalPlayer, nextScan = 0 }
	trackers[char] = tracker
	scan(tracker)
	char.DescendantAdded:Connect(function(d)
		if d:IsA("BasePart") then
			local side = footSide(d.Name)
			if side then addFoot(tracker, d, side) end
		end
	end)
	char.AncestryChanged:Connect(function(_, parent)
		if not parent then trackers[char] = nil end
	end)
end

local function watch(player)
	if player.Character then register(player, player.Character) end
	player.CharacterAdded:Connect(function(char) register(player, char) end)
end

for _, p in Players:GetPlayers() do watch(p) end
Players.PlayerAdded:Connect(watch)
if Workspace.CurrentCamera then exclude(Workspace.CurrentCamera) end

local function lowestY(cf, s)
	return cf.Position.Y - 0.5 * (math.abs(cf.XVector.Y) * s.X + math.abs(cf.YVector.Y) * s.Y + math.abs(cf.ZVector.Y) * s.Z)
end

local function longAxis(cf, s)
	local best, score = nil, -1
	for _, pair in { { cf.XVector, s.X }, { cf.YVector, s.Y }, { cf.ZVector, s.Z } } do
		local h = Vector3.new(pair[1].X, 0, pair[1].Z)
		local sc = h.Magnitude * pair[2]
		if sc > score then
			score = sc
			best = h.Magnitude > 0.05 and h.Unit * pair[2] or nil
		end
	end
	return best
end

local stepsThisFrame = 0

local function updateFootFx(tracker, foot, now, camPos)
	local part = foot.part
	if not part.Parent then
		tracker.feet[part] = nil
		return
	end
	local cf, size = part.CFrame, part.Size
	local pos = cf.Position
	local dt = foot.t and now - foot.t or 1 / 60
	if not tracker.isLocal and dt < 1 / 30 then return end
	foot.t = now
	local S = foot.state.size
	local bottom = lowestY(cf, size)
	local rayUp = math.max(2, S * 0.8)
	local rayLen = rayUp + math.max(8, S * 3)

	local best
	local rays = tracker.isLocal and LOCAL_RAYS or OTHER_RAYS
	local offsets = { Vector3.zero }
	if rays > 1 then
		local axis = longAxis(cf, size)
		if axis then offsets = { Vector3.zero, axis * 0.35, -axis * 0.35 } end
	end
	for _, o in offsets do
		local hit = cast(pos.X + o.X, bottom, pos.Z + o.Z, rayUp, rayLen)
		if hit and hit.Material ~= Enum.Material.Water then
			local g = bottom - hit.Position.Y
			if not best or g < best.gap then best = { gap = g, hit = hit } end
		end
	end
	if not best then
		foot.state.gap = nil
		foot.prev = pos
		return
	end

	local hspeed = 0
	if foot.prev then
		local d = pos - foot.prev
		hspeed = Vector3.new(d.X, 0, d.Z).Magnitude / math.max(dt, 1 / 240)
	end
	local prevPos = foot.prev or pos
	foot.prev = pos

	local event, intensity, frac, dragging = updateFoot(foot.state, best.gap, hspeed, now, dt)
	local hit = best.hit
	if event and stepsThisFrame < MAX_STEPS_PER_FRAME and (camPos - pos).Magnitude <= RANGE then
		stepsThisFrame += 1
		local at = prevPos:Lerp(pos, frac)
		local contact = Vector3.new(at.X, hit.Position.Y, at.Z)
		burst(contact, hit.Normal, groundColor(hit), foot.k, intensity, nil)
		tracker.char:SetAttribute("LastFootstep", foot.side)
	elseif dragging and not event and now - foot.lastDrag > 0.16 and stepsThisFrame < MAX_STEPS_PER_FRAME and (camPos - pos).Magnitude <= RANGE then
		local d = pos - prevPos
		local h = Vector3.new(d.X, 0, d.Z)
		if h.Magnitude > 1e-3 then
			foot.lastDrag = now
			stepsThisFrame += 1
			burst(Vector3.new(pos.X, hit.Position.Y, pos.Z), hit.Normal, groundColor(hit), foot.k, 0.3, -h.Unit)
		end
	end
end

RunService.Heartbeat:Connect(function()
	local cam = Workspace.CurrentCamera
	if not cam then return end
	local camPos = cam.CFrame.Position
	local now = os.clock()
	stepsThisFrame = 0
	for char, tracker in trackers do
		if not char.Parent then
			trackers[char] = nil
		else
			if next(tracker.feet) == nil and now >= tracker.nextScan then
				tracker.nextScan = now + 2
				scan(tracker)
			end
			local root = char.PrimaryPart or char:FindFirstChild("HumanoidRootPart")
			if root and (tracker.isLocal or (root.Position - camPos).Magnitude <= RANGE) then
				for _, foot in tracker.feet do
					updateFootFx(tracker, foot, now, camPos)
				end
			end
		end
	end
end)
