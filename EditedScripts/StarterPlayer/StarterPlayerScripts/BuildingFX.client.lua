local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local Workspace = game:GetService("Workspace")
local GeometryService = game:GetService("GeometryService")

local RUMBLE_TIME = 0.3
local COLLAPSE_TIME = 1.4
local DUST_EMITTERS = 6
local DUST_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local DUST_COLOR = ColorSequence.new(Color3.fromRGB(168, 158, 144), Color3.fromRGB(112, 110, 106))
local FX_DISTANCE = 900
local DEBRIS_GROUP = "CollapseDebris"
local DARK = Color3.new(0, 0, 0)

local CARVE_DISTANCE = 260
local SMOKE_DISTANCE = 450
local MAX_CARVES = 8
local MAX_CHUNKS = 48
local CHUNK_LIFE = 3
local CHUNK_SETTLE = 2
local MIN_CHUNK_SIZE = 1.5
local SOUND_GAP = 0.35
local SHOCKWAVE_GAP = 1.2
local CHUNK_FADE = 1.5
local TUNNEL_DISTANCE = 900
local FRACTURE_DISTANCE = 900
local MAX_TUNNELS = 4
local MAX_FRACTURES = 3
local MAX_SMOKE = 6
local CARVE_COOLDOWN = 0.35
local LEFTOVER_SPREAD = 0.85
local LEFTOVER_HEIGHT = 0.14
local LEFTOVER_MIN_H = 0.8
local LEFTOVER_MAX_H = 3.5
local LEFTOVER_START = 0.15
local LEFTOVER_GROW = COLLAPSE_TIME + 0.6
local CARVE_OPTIONS = {
	CollisionFidelity = Enum.CollisionFidelity.Box,
	RenderFidelity = Enum.RenderFidelity.Automatic,
	FluidFidelity = Enum.FluidFidelity.Automatic,
	SplitApart = false,
}
local PIECE_OPTIONS = {
	CollisionFidelity = Enum.CollisionFidelity.Box,
	RenderFidelity = Enum.RenderFidelity.Performance,
	FluidFidelity = Enum.FluidFidelity.Automatic,
	SplitApart = true,
}
local SHAKE = 0.3
local STUB_SINK = 0.9
local STUB_TILT = 0.35
local SCAR_HOLES = 1
local SCAR_STEP = 0.35
local HOLE_SMOKE_PER_BUILDING = 5
local MAX_HOLE_SMOKE = 20
local GLOBAL_WIND = Vector3.new(9, 0, 4)
local carving, smokeCount, fracturing, holeSmokeCount = 0, 0, 0, 0
local heavy = 0
local MAX_HEAVY = 3
pcall(function()
	if Workspace.GlobalWind.Magnitude < 0.1 then Workspace.GlobalWind = GLOBAL_WIND end
end)
local chunkQueue = {}
local lastSound = {}
local lastShockwave = 0

local function soundReady(key)
	local now = os.clock()
	if now - (lastSound[key] or 0) < SOUND_GAP then return false end
	lastSound[key] = now
	return true
end

-- Explosion sprite, values copied from the reference pull (ref/particles/Workspace.json ->
-- Workspace/Part/ParticleEmitter). EXPLOSION_SIZE is that emitter's Size, scaled per building.
local EXPLOSION_TEXTURE = "rbxassetid://9135699136"
local EXPLOSION_SIZE = 55
local EXPLOSION_SIZE_VARIANCE = 0.25 -- each explosion is randomly +/- this fraction of its size
local EXPLOSION_LIFETIME = 1.1
local EXPLOSION_SPEED = 1
local EXPLOSION_DISTANCE = 700
local MAX_EXPLOSIONS = 40
local BEAM_BOOM_INTERVAL = 0.04
local explosionCount = 0
local carveDisabled = false
local replaced = setmetatable({}, { __mode = "k" })

local SFX_COLLAPSE = "rbxassetid://127181227297856"
local SFX_BUILDING_HITS = { "rbxassetid://138817960173178", "rbxassetid://104781713803672", "rbxassetid://9116546325" }
local SFX_BEAM_DESTROY = "rbxassetid://107951013957044"
local SFX_BEAM_DESTROY_VOLUME = 10
local PITCH_VARIANCE_COLLAPSE = 0.08 -- collapse sound plays at 1 +/- this
local PITCH_VARIANCE_BEAM_DESTROY = 0.12
local SFX_FLICKER = "rbxassetid://5948753051"
local SFX_COLLAPSE_VOLUME = 10
local SFX_HIT_VOLUME = 10
local SFX_FLICKER_VOLUME = 10

local remote = ReplicatedStorage:WaitForChild("BuildingFX")

local function lerp(a, b, t) return a + (b - a) * t end
local function rand(a, b) return a + math.random() * (b - a) end
local function maxAxis(part)
	return math.max(part.Size.X, part.Size.Y, part.Size.Z) / 2
end

local function easeLinear(p) return p end
local function easeInOut(p)
	if p < 0.5 then return 2 * p * p end
	return 1 - (-2 * p + 2) ^ 2 / 2
end
local function easeCollapse(p) return p ^ 1.7 end
local function easeTilt(p) return p ^ 1.6 end

local function nearCamera(position)
	local camera = Workspace.CurrentCamera
	return camera ~= nil and (camera.CFrame.Position - position).Magnitude <= FX_DISTANCE
end

local function pitchVar(variance) return 1 + (math.random() * 2 - 1) * variance end

local function playOneShot(parent, soundId, volume, lifetime, pitch)
	if not parent or not parent.Parent or not soundReady(soundId) then return end
	local s = Instance.new("Sound")
	s.SoundId = soundId
	s.Volume = volume
	s.RollOffMaxDistance = 400
	s.PlaybackSpeed = pitch or 1
	s.Parent = parent
	s:Play()
	Debris:AddItem(s, lifetime or 8)
end

local function playHitSound(base)
	if not base or not base.Parent or not soundReady("hit") then return end
	local template = remote:FindFirstChild("HitSound")
	if template and template:IsA("Sound") then
		local s = template:Clone()
		s.Volume = 10
		s.Parent = base
		s:Play()
		Debris:AddItem(s, 5)
	end
	playOneShot(base, SFX_BUILDING_HITS[math.random(#SFX_BUILDING_HITS)], SFX_HIT_VOLUME, 6)
end

local states = setmetatable({}, { __mode = "k" })
local tracked = setmetatable({}, { __mode = "k" })
local active = {}
local heartbeat = nil

local function getState(building)
	if not building or not building.Parent then return nil end
	local existing = states[building]
	if existing then
		if existing.base.Parent then return existing end
		states[building] = nil
	end
	local base = building:FindFirstChild("BuildingBase")
	if not base or not base:IsA("BasePart") then return nil end

	local parts, origCFs, slot, windows = {}, {}, {}, {}
	local minY = math.huge
	local maxY = -math.huge
	for _, d in building:GetDescendants() do
		if d:IsA("BasePart") and not d.Name:lower():find("leftover") then
			table.insert(parts, d)
			table.insert(origCFs, d.CFrame)
			slot[d] = #parts
			if d:IsA("UnionOperation") and d.Name:lower():find("window", 1, true) then table.insert(windows, d) end
			minY = math.min(minY, d.Position.Y - d.Size.Y / 2)
			maxY = math.max(maxY, d.Position.Y + d.Size.Y / 2)
		end
	end
	if #parts == 0 then return nil end

	local groundParams = RaycastParams.new()
	groundParams.FilterType = Enum.RaycastFilterType.Exclude
	groundParams.RespectCanCollide = true
	local ignored = { building }
	for _, player in game:GetService("Players"):GetPlayers() do
		if player.Character then table.insert(ignored, player.Character) end
	end
	groundParams.FilterDescendantsInstances = ignored
	local ground = Workspace:Raycast(base.Position, Vector3.new(0, -(base.Size.Magnitude + 40), 0), groundParams)
	local groundY = ground and ground.Position.Y or minY

	local leftovers = {}
	for _, c in building:GetChildren() do
		if c:IsA("BasePart") and c.Name:lower():find("leftover") then
			local size, cf = c.Size, c.CFrame
			local h = math.clamp(size.Y * LEFTOVER_HEIGHT, math.min(LEFTOVER_MIN_H, size.Y), LEFTOVER_MAX_H)
			local bottom = math.max(cf.Position.Y - size.Y / 2, groundY - h * 0.1) - h * 0.3
			table.insert(leftovers, {
				part = c,
				size = size,
				cf = cf,
				flatSize = Vector3.new(size.X * LEFTOVER_SPREAD, h, size.Z * LEFTOVER_SPREAD),
				flatCF = cf.Rotation + Vector3.new(cf.Position.X, bottom + h / 2, cf.Position.Z),
				startSize = Vector3.new(size.X * LEFTOVER_START, h * 0.3, size.Z * LEFTOVER_START),
				startCF = cf.Rotation + Vector3.new(cf.Position.X, bottom + h * 0.15, cf.Position.Z),
				tweens = {},
			})
		end
	end

	local basePos = base.Position
	local footW, footD = base.Size.X, base.Size.Z
	local s = {
		building = building,
		base = base,
		parts = parts,
		leftovers = leftovers,
		origCFs = origCFs,
		origCFs0 = table.clone(origCFs),
		slot = slot,
		windows = windows,
		cur = {},
		hid = {},
		offset = CFrame.new(),
		carves = 0,
		tunnels = 0,
		chunks = {},
		groundY = groundY,
		decals = {},
		lastCarve = 0,
		lastBoom = 0,
		carving = false,
		mat = base.Material,
		color = base.Color,
		cframes = table.create(#parts),
		pivot = Vector3.new(basePos.X, minY, basePos.Z),
		basePos = basePos,
		baseCF = base.CFrame,
		topY = maxY,
		dustToken = 0,
		footW = footW,
		footD = footD,
		shakeScale = math.clamp(maxAxis(base) / 25, 0.4, 2.5),
		dustScale = math.clamp(math.max(footW, footD) / 8, 3, 14),
		pose = { sink = 0, tx = 0, tz = 0 },
		anim = nil,
		jolt = nil,
		seed = math.random() * 1000,
		epoch = 0,
		holeSmoke = {},
		scarred = false,
		collapsing = false,
		caveAmt = 0,
		caveDrop = 0,
	}
	states[building] = s
	return s
end

local function stopLeftovers(s)
	for _, l in s.leftovers do
		for _, t in l.tweens do t:Cancel() end
		table.clear(l.tweens)
	end
end

local function setLeftovers(s, mode)
	stopLeftovers(s)
	for _, l in s.leftovers do
		if l.part.Parent then
			if mode == "start" then
				l.part.Size, l.part.CFrame = l.startSize, l.startCF
			elseif mode == "flat" then
				l.part.Size, l.part.CFrame = l.flatSize, l.flatCF
			else
				l.part.Size, l.part.CFrame = l.size, l.cf
			end
		end
	end
end

local function spreadLeftovers(s)
	stopLeftovers(s)
	for _, l in s.leftovers do
		if l.part.Parent then
			local info = TweenInfo.new(LEFTOVER_GROW * rand(0.9, 1.1), Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			local t = TweenService:Create(l.part, info, { Size = l.flatSize, CFrame = l.flatCF })
			table.insert(l.tweens, t)
			t:Play()
		end
	end
end

local function apply(s, sx, sy, sz, rx, rz)
	local pose = s.pose
	local rot = CFrame.Angles(pose.tx + rx, 0, pose.tz + rz)
	local offset = CFrame.new(sx, sy - pose.sink, sz) * CFrame.new(s.pivot) * rot * CFrame.new(-s.pivot)
	s.offset = offset
	local cframes, origCFs = s.cframes, s.origCFs
	local caveY, caveAmt = s.caveY, s.caveAmt
	if caveY and caveAmt > 0 then
		local drop = CFrame.new(0, -caveAmt * s.caveDrop, 0)
		for i = 1, #s.parts do
			local o = origCFs[i]
			cframes[i] = o.Position.Y > caveY and drop * offset * o or offset * o
		end
	else
		for i = 1, #s.parts do cframes[i] = offset * origCFs[i] end
	end
	pcall(Workspace.BulkMoveTo, Workspace, s.parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

local function step(s, now)
	local pose = s.pose
	local amp = 0
	local anim = s.anim
	if anim then
		local p = math.clamp((now - anim.t0) / anim.dur, 0, 1)
		local e = anim.ease(p)
		local te = anim.tiltEase(p)
		pose.sink = lerp(anim.from.sink, anim.to.sink, e)
		pose.tx = lerp(anim.from.tx, anim.to.tx, te)
		pose.tz = lerp(anim.from.tz, anim.to.tz, te)
		amp = anim.amp * math.sin(math.pi * p ^ 0.6)
		if p >= 1 then s.anim = nil end
	end
	local jolt = s.jolt
	if jolt then
		local jp = (now - jolt.t0) / jolt.dur
		if jp >= 1 then
			s.jolt = nil
		else
			amp += jolt.amp * (1 - jp) ^ 2
		end
	end
	local cave = s.caveAnim
	if cave then
		local cp = math.clamp((now - cave.t0) / cave.dur, 0, 1)
		s.caveAmt = cp ^ 1.6
		amp += 1.2 * math.sin(math.pi * cp)
		if cp >= 1 then s.caveAnim = nil end
	end
	local sx, sy, sz, rx, rz = 0, 0, 0, 0, 0
	if amp > 0.001 then
		local t = now * 24
		local ts = amp * s.shakeScale * SHAKE
		local seed = s.seed
		sx = math.noise(t, seed, 0.5) * 2 * ts
		sy = math.noise(t, seed, 10.5) * ts
		sz = math.noise(t, seed, 20.5) * 2 * ts
		rx = math.noise(t, seed, 30.5) * 0.012 * amp * SHAKE
		rz = math.noise(t, seed, 40.5) * 0.012 * amp * SHAKE
	end
	local running = s.anim ~= nil or s.jolt ~= nil or s.caveAnim ~= nil
	local cam = Workspace.CurrentCamera
	local dist = cam and (cam.CFrame.Position - s.basePos).Magnitude or 0
	local interval = dist > 600 and 1 / 12 or dist > 300 and 1 / 30 or 0
	if not running or now - (s.lastApply or 0) >= interval then
		s.lastApply = now
		apply(s, sx, sy, sz, rx, rz)
	end
	return running
end

local function onHeartbeat()
	local now = os.clock()
	for s in active do
		if not s.base.Parent or not step(s, now) then
			active[s] = nil
		end
	end
	if next(active) == nil and heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
end

local function activate(s)
	active[s] = true
	if not heartbeat then
		heartbeat = RunService.Heartbeat:Connect(onHeartbeat)
	end
end

local function startAnim(s, sink, tx, tz, dur, amp, ease, tiltEase)
	s.seed = math.random() * 1000
	local pose = s.pose
	s.anim = {
		from = { sink = pose.sink, tx = pose.tx, tz = pose.tz },
		to = { sink = sink, tx = tx, tz = tz },
		t0 = os.clock(), dur = dur, amp = amp,
		ease = ease, tiltEase = tiltEase or ease,
	}
	activate(s)
end

local function addJolt(s, amp, dur)
	local current = s.jolt
	if current and current.amp * (1 - (os.clock() - current.t0) / current.dur) > amp then return end
	s.seed = math.random() * 1000
	s.jolt = { amp = amp, dur = dur, t0 = os.clock() }
	activate(s)
end

local function setPose(s, sink, tx, tz)
	s.anim, s.jolt = nil, nil
	active[s] = nil
	s.pose.sink, s.pose.tx, s.pose.tz = sink, tx, tz
	apply(s, 0, 0, 0, 0, 0)
end

local function dust(s, count, sources)
	if not nearCamera(s.pivot) then return end
	local clock = os.clock()
	if count < 30 and s.lastDust and clock - s.lastDust < 0.35 then return end
	s.lastDust = clock
	for _ = 1, sources do
		local att = Instance.new("Attachment")
		att.Parent = Workspace.Terrain
		att.WorldPosition = s.pivot + Vector3.new(rand(-s.footW / 2, s.footW / 2) * 0.8, 0.5, rand(-s.footD / 2, s.footD / 2) * 0.8)
		local e = Instance.new("ParticleEmitter")
		e.WindAffectsDrag = true
		e.Texture = "rbxasset://textures/particles/smoke_main.dds"
		e.Rate = 0
		e.Lifetime = NumberRange.new(2, 4)
		e.Speed = NumberRange.new(8, 26)
		e.SpreadAngle = Vector2.new(75, 75)
		e.EmissionDirection = Enum.NormalId.Top
		e.Rotation = NumberRange.new(0, 360)
		e.RotSpeed = NumberRange.new(-40, 40)
		e.Drag = 2
		e.Acceleration = Vector3.new(0, 1.5, 0)
		e.Color = ColorSequence.new(Color3.fromRGB(155, 145, 130), Color3.fromRGB(105, 105, 105))
		e.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, s.dustScale * 0.4),
			NumberSequenceKeypoint.new(1, s.dustScale * 1.6),
		})
		e.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.68),
			NumberSequenceKeypoint.new(0.6, 0.85),
			NumberSequenceKeypoint.new(1, 1),
		})
		e.Parent = att
		e:Emit(count)
		Debris:AddItem(att, 7)
	end
end

local function newSpreadEmitter(scale)
	local e = Instance.new("ParticleEmitter")
	e.WindAffectsDrag = true
	e.Texture = DUST_TEXTURE
	e.Rate = 0
	e.Lifetime = NumberRange.new(2.5, 4.5)
	e.Speed = NumberRange.new(6, 12)
	e.SpreadAngle = Vector2.new(22, 22)
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-30, 30)
	e.Drag = 2.2
	e.Acceleration = Vector3.new(0, 1.2, 0)
	e.LightEmission = 0
	e.Color = DUST_COLOR
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, scale * 0.5),
		NumberSequenceKeypoint.new(1, scale * 2.2),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.7),
		NumberSequenceKeypoint.new(0.5, 0.86),
		NumberSequenceKeypoint.new(1, 1),
	})
	return e
end

local function newBillowEmitter(scale)
	local e = Instance.new("ParticleEmitter")
	e.WindAffectsDrag = true
	e.Texture = DUST_TEXTURE
	e.Rate = 0
	e.Lifetime = NumberRange.new(3, 5)
	e.Speed = NumberRange.new(4, 10)
	e.SpreadAngle = Vector2.new(55, 55)
	e.EmissionDirection = Enum.NormalId.Top
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-25, 25)
	e.Drag = 1.6
	e.Acceleration = Vector3.new(0, 2.2, 0)
	e.LightEmission = 0
	e.Color = DUST_COLOR
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, scale * 0.8),
		NumberSequenceKeypoint.new(1, scale * 2.8),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.72),
		NumberSequenceKeypoint.new(0.55, 0.88),
		NumberSequenceKeypoint.new(1, 1),
	})
	return e
end

local function collapseDust(s, duration, intensity)
	if not nearCamera(s.pivot) then return end
	s.dustToken += 1
	local mine = s.dustToken
	local center = Vector3.new(s.basePos.X, s.pivot.Y, s.basePos.Z)
	local ring = {}
	for i = 1, DUST_EMITTERS do
		local a = (i - 1) / DUST_EMITTERS * math.pi * 2 + rand(-0.2, 0.2)
		local edge = (s.baseCF * CFrame.new(math.cos(a) * s.footW * 0.45, 0, math.sin(a) * s.footD * 0.45)).Position
		local pos = Vector3.new(edge.X, s.pivot.Y + 1, edge.Z)
		local out = Vector3.new(pos.X - center.X, 0, pos.Z - center.Z)
		out = out.Magnitude < 0.1 and Vector3.xAxis or out.Unit
		local att = Instance.new("Attachment")
		att.Parent = Workspace.Terrain
		att.WorldCFrame = CFrame.lookAt(pos, pos + out + Vector3.new(0, 0.15, 0)) * CFrame.Angles(-math.pi / 2, 0, 0)
		local e = newSpreadEmitter(s.dustScale)
		e.Parent = att
		table.insert(ring, { att = att, emitter = e })
	end
	local top = Instance.new("Attachment")
	top.Parent = Workspace.Terrain
	top.WorldPosition = Vector3.new(center.X, s.topY, center.Z)
	local billow = newBillowEmitter(s.dustScale)
	billow.Parent = top

	task.spawn(function()
		local t0 = os.clock()
		local finished = false
		while s.dustToken == mine and s.base.Parent do
			local p = (os.clock() - t0) / duration
			if p >= 1 then
				finished = true
				break
			end
			local grow = p ^ 1.4
			for _, r in ring do
				r.emitter.Rate = (3 + 15 * grow) * intensity
				r.emitter.Speed = NumberRange.new(5 + 14 * grow, 10 + 26 * grow)
			end
			local roof = math.max(s.topY - s.pose.sink, s.pivot.Y + 2)
			top.WorldPosition = Vector3.new(
				center.X + rand(-s.footW / 2, s.footW / 2) * 0.7,
				roof,
				center.Z + rand(-s.footD / 2, s.footD / 2) * 0.7
			)
			billow:Emit(math.floor((2.1 + 1.4 * grow) * intensity + 0.5))
			task.wait(0.1)
		end
		for _, r in ring do
			r.emitter.Rate = 0
			if finished and intensity >= 1 then
				r.emitter.Speed = NumberRange.new(18, 36)
				r.emitter:Emit(22)
			end
		end
		task.delay(6, function()
			for _, r in ring do r.att:Destroy() end
			top:Destroy()
		end)
	end)
end

local function smokePuff(pos, scale, duration, rate, cap)
	if smokeCount >= (cap or MAX_SMOKE) then return end
	smokeCount += 1
	local att = Instance.new("Attachment")
	att.Parent = Workspace.Terrain
	att.WorldPosition = pos
	local e = Instance.new("ParticleEmitter")
	e.WindAffectsDrag = true
	e.Texture = DUST_TEXTURE
	e.Rate = rate * 0.4
	e.Lifetime = NumberRange.new(2, 3.5)
	e.Speed = NumberRange.new(3, 9)
	e.SpreadAngle = Vector2.new(35, 35)
	e.EmissionDirection = Enum.NormalId.Top
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-25, 25)
	e.Drag = 1.8
	e.Acceleration = Vector3.new(0, 2.4, 0)
	e.LightEmission = 0
	e.Color = ColorSequence.new(Color3.fromRGB(120, 116, 110), Color3.fromRGB(70, 70, 70))
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, scale * 0.5),
		NumberSequenceKeypoint.new(1, scale * 2.4),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.7),
		NumberSequenceKeypoint.new(0.6, 0.88),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Parent = att
	TweenService:Create(e, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rate = 0 }):Play()
	task.delay(duration + 3.6, function()
		smokeCount -= 1
		att:Destroy()
	end)
end

local function clearHoleSmoke(s)
	for _, att in s.holeSmoke do
		if att.Parent then att:Destroy() end
		holeSmokeCount -= 1
	end
	table.clear(s.holeSmoke)
end

local function holeSmoke(s, pos, scale)
	if #s.holeSmoke >= HOLE_SMOKE_PER_BUILDING or holeSmokeCount >= MAX_HOLE_SMOKE then return end
	holeSmokeCount += 1
	local att = Instance.new("Attachment")
	att.Parent = Workspace.Terrain
	att.WorldPosition = pos
	local e = Instance.new("ParticleEmitter")
	e.WindAffectsDrag = true
	e.Texture = DUST_TEXTURE
	e.Rate = 4
	e.Lifetime = NumberRange.new(3, 5)
	e.Speed = NumberRange.new(4, 9)
	e.SpreadAngle = Vector2.new(18, 18)
	e.EmissionDirection = Enum.NormalId.Top
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-20, 20)
	e.Drag = 1.2
	e.Acceleration = Vector3.new(0, 3, 0)
	e.LightEmission = 0
	e.Color = ColorSequence.new(Color3.fromRGB(70, 68, 66), Color3.fromRGB(38, 38, 38))
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, scale * 0.5),
		NumberSequenceKeypoint.new(1, scale * 2.4),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.7),
		NumberSequenceKeypoint.new(0.6, 0.86),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Parent = att
	table.insert(s.holeSmoke, att)
end

local explosionTemplate = nil
local function getExplosionTemplate()
	if explosionTemplate then return explosionTemplate end
	local e = Instance.new("ParticleEmitter")
	e.WindAffectsDrag = true
	e.Texture = EXPLOSION_TEXTURE
	e.Enabled = false
	e.Rate = 0
	e.Lifetime = NumberRange.new(EXPLOSION_LIFETIME, EXPLOSION_LIFETIME)
	e.Speed = NumberRange.new(EXPLOSION_SPEED, EXPLOSION_SPEED)
	e.SpreadAngle = Vector2.new(0, 0)
	e.EmissionDirection = Enum.NormalId.Top
	e.Orientation = Enum.ParticleOrientation.FacingCamera
	e.Shape = Enum.ParticleEmitterShape.Box
	e.Drag = 0
	e.Acceleration = Vector3.zero
	e.Rotation = NumberRange.new(0, 0)
	e.RotSpeed = NumberRange.new(0, 0)
	e.Brightness = 1
	e.LightEmission = 0
	e.LightInfluence = 1
	e.LockedToPart = true
	e.ZOffset = 0
	e.Squash = NumberSequence.new(0)
	e.TimeScale = 1
	e.VelocityInheritance = 0
	e.WindAffectsDrag = true
	e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	e.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
	e.ShapePartial = 1
	-- the texture is a 1024x1024 8x8 flipbook sheet: play its 64 frames once over each particle's life
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid8x8
	e.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	e.FlipbookFramerate = NumberRange.new(1, 1)
	e.FlipbookStartRandom = false
	e.FlipbookBlendFrames = true
	e.Color = ColorSequence.new(Color3.new(1, 1, 1))
	e.Transparency = NumberSequence.new(0)
	explosionTemplate = e
	return e
end

-- One explosion sprite at pos. scale 1 = the reference's full 30 stud size.
local function explosionFX(pos, scale)
	if explosionCount >= MAX_EXPLOSIONS then return end
	local cam = Workspace.CurrentCamera
	if not cam or (cam.CFrame.Position - pos).Magnitude > EXPLOSION_DISTANCE then return end
	explosionCount += 1
	if os.clock() - lastShockwave >= SHOCKWAVE_GAP then
		lastShockwave = os.clock()
		local shockwave = Instance.new("Explosion")
		shockwave.BlastPressure = 0
		shockwave.BlastRadius = math.clamp(EXPLOSION_SIZE * scale * 0.5, 4, 60)
		shockwave.DestroyJointRadiusPercent = 0
		shockwave.ExplosionType = Enum.ExplosionType.NoCraters
		shockwave.Position = pos
		shockwave.Parent = Workspace
		Debris:AddItem(shockwave, 2)
	end
	local att = Instance.new("Attachment")
	att.Parent = Workspace.Terrain
	att.WorldPosition = pos
	local e = getExplosionTemplate():Clone()
	e.Size = NumberSequence.new(EXPLOSION_SIZE * scale * rand(1 - EXPLOSION_SIZE_VARIANCE, 1 + EXPLOSION_SIZE_VARIANCE))
	e.Parent = att
	e:Emit(1)
	task.delay(EXPLOSION_LIFETIME + 0.25, function()
		explosionCount -= 1
		att:Destroy()
	end)
end

-- random point inside the building's footprint at fraction h (0 = ground, 1 = roof) of its height,
-- carried along with the collapse pose so bursts stay on the falling building
local function buildingPoint(s, h)
	local local0 = (s.baseCF * CFrame.new(rand(-s.footW / 2, s.footW / 2) * 0.8, 0, rand(-s.footD / 2, s.footD / 2) * 0.8)).Position
	local p0 = Vector3.new(local0.X, lerp(s.pivot.Y, s.topY, h), local0.Z)
	return s.offset * p0
end

local function explosionScale(s)
	return math.clamp(s.dustScale / 8, 0.35, 1.75)
end

local function canExplode(s)
	return s.collapsing or s.building:GetAttribute("FXState") ~= "Destroyed"
end

-- bursts spread across a collapse; token check stops them if the building respawns
local function collapseExplosions(s, duration, count, epoch, strength)
	if not nearCamera(s.pivot) then return end
	task.spawn(function()
		local t0 = os.clock()
		for i = 1, count do
			if s.epoch ~= epoch or not s.base.Parent then return end
			local p = (i - 1) / math.max(count - 1, 1)
			explosionFX(buildingPoint(s, rand(0.05, 0.95)), explosionScale(s) * rand(0.45, 0.9) * strength * (0.7 + 0.4 * p))
			local wait = t0 + duration * i / count - os.clock()
			if wait > 0 then task.wait(wait) end
		end
	end)
end

local function surfacePoint(h, lp)
	lp = Vector3.new(math.clamp(lp.X, -h.X, h.X), math.clamp(lp.Y, -h.Y, h.Y), math.clamp(lp.Z, -h.Z, h.Z))
	if h.X - math.abs(lp.X) < h.Z - math.abs(lp.Z) then
		local sg = lp.X >= 0 and 1 or -1
		return Vector3.new(sg * h.X, lp.Y, lp.Z), Vector3.new(sg, 0, 0)
	end
	local sg = lp.Z >= 0 and 1 or -1
	return Vector3.new(lp.X, lp.Y, sg * h.Z), Vector3.new(0, 0, sg)
end

local function makeSpecs(s, hitPos, mode, frac)
	local cf, size = s.baseCF, s.base.Size
	local h = size / 2
	local function randomLocal()
		return Vector3.new(rand(-h.X, h.X), rand(-h.Y * 0.6, h.Y), rand(-h.Z, h.Z))
	end
	local specs = {}
	if mode == "crumble" then
		local r = math.min(math.clamp(math.min(size.X, size.Z) * 0.26, 3, 14), math.max(size.X, size.Z) * 0.2)
		local groundLocal = -h.Y + math.min(s.pose.sink + size.Y * 0.08, size.Y)
		for _ = 1, 3 do
			local lp, normal = surfacePoint(h, randomLocal())
			lp = Vector3.new(lp.X, groundLocal + rand(-r * 0.2, r * 1.2), lp.Z)
			table.insert(specs, {
				cf = cf * CFrame.new(lp - normal * r * 0.4) * CFrame.Angles(rand(0, 6), rand(0, 6), rand(0, 6)),
				size = Vector3.new(r * rand(1.4, 2.6), r * rand(1.0, 1.8), r * rand(1.4, 2.6)),
				out = cf:VectorToWorldSpace(normal),
			})
		end
		return specs
	end
	if mode == "scar" or mode == "rip" then
		local rip = mode == "rip"
		local r = math.min(math.clamp(math.min(size.X, size.Z) * (rip and 0.42 or 0.3), rip and 6 or 4, rip and 26 or 18), math.max(size.X, size.Z) * (rip and 0.28 or 0.2))
		local lowY = math.max(-h.Y * 0.55, h.Y - (size.Y - s.pose.sink))
		for _ = 1, rip and 2 or 2 do
			local lp, normal = surfacePoint(h, randomLocal())
			lp = Vector3.new(lp.X, rand(lowY, h.Y * 0.9), lp.Z)
			table.insert(specs, {
				cf = cf * CFrame.new(lp - normal * r * 0.35) * CFrame.Angles(rand(0, 6), rand(0, 6), rand(0, 6)),
				size = Vector3.new(r * rand(1.3, 2.4), r * rand(1.3, 2.4), r * rand(1.3, 2.4)),
				out = cf:VectorToWorldSpace(normal),
			})
		end
		return specs
	end
	if mode == "final" then
		local r = math.min(math.clamp(math.min(size.X, size.Z) * 0.36, 5, 24), math.max(size.X, size.Z) * 0.18)
		local y = h.Y * 0.85 - frac * h.Y * 1.5
		for _ = 1, 2 do
			local lp, normal = surfacePoint(h, randomLocal())
			lp = Vector3.new(lp.X, y + rand(-h.Y * 0.15, h.Y * 0.15), lp.Z)
			table.insert(specs, {
				cf = cf * CFrame.new(lp - normal * r * 0.4) * CFrame.Angles(rand(0, 6), rand(0, 6), rand(0, 6)),
				size = Vector3.new(r * rand(1.2, 2.2), r * rand(1.2, 2.2), r * rand(1.2, 2.2)),
				out = cf:VectorToWorldSpace(normal),
			})
		end
		return specs
	end
	local lp, normal = surfacePoint(h, hitPos and cf:PointToObjectSpace(hitPos) or randomLocal())
	local beam = mode == "beam"
	local r = math.min(
		math.clamp(math.min(size.X, size.Z) * 0.34, 4, 22) * (beam and (1.3 + frac * 1.2) or 1),
		math.max(size.X, size.Z) * 0.18
	)
	local worldOut = cf:VectorToWorldSpace(normal)
	for i = 1, beam and (3 + math.floor(frac * 2.99)) or 1 do
		local jitter = i == 1 and Vector3.zero or Vector3.new(rand(-1, 1), rand(-1, 1), rand(-1, 1)) * r * 1.4
		table.insert(specs, {
			cf = cf * CFrame.new(lp + jitter - normal * r * 0.4) * CFrame.Angles(rand(0, 6), rand(0, 6), rand(0, 6)),
			size = Vector3.new(r * rand(1.1, 2), r * rand(1.1, 2), r * rand(1.1, 2)),
			out = worldOut,
		})
	end
	return specs
end

local function nearSpecs(part, specs, offset)
	local pcf, half = part.CFrame, part.Size / 2
	for _, sp in specs do
		local l = pcf:PointToObjectSpace((offset * sp.cf).Position)
		local c = Vector3.new(math.clamp(l.X, -half.X, half.X), math.clamp(l.Y, -half.Y, half.Y), math.clamp(l.Z, -half.Z, half.Z))
		if (l - c).Magnitude <= sp.size.Magnitude * 0.6 then return true end
	end
	return false
end

local function swapIn(s, orig, new)
	local idx = s.slot[orig]
	local prev = s.cur[orig]
	if not s.hid[orig] then
		s.hid[orig] = orig.Transparency
		orig.Transparency = 1
	end
	if new then
		s.origCFs[idx] = new.CFrame
		new.CFrame = s.offset * new.CFrame
		if s.building:GetAttribute("FXState") == "Destroyed" and table.find(s.windows, orig) then
			new.Material, new.Color = Enum.Material.Glass, DARK
		end
		new.Parent = s.building
		s.parts[idx] = new
	else
		s.parts[idx] = orig
	end
	s.cur[orig] = new or false
	replaced[orig] = new
	if prev then prev:Destroy() end
end

local function style(part, look)
	part.Material, part.Color, part.Transparency = look.material, look.color, look.transparency
	if part:IsA("PartOperation") then part.UsePartColor = look.usePartColor end
end

local function restProxy(s, orig)
	local cur = s.cur[orig]
	if cur == false then return nil end
	local src = cur or orig
	local proxy = src:Clone()
	if not proxy then return nil end
	proxy:ClearAllChildren()
	proxy.CFrame = s.origCFs[s.slot[orig]]
	local look = {
		material = src.Material,
		color = src.Color,
		transparency = cur and cur.Transparency or s.hid[orig] or orig.Transparency,
		usePartColor = src:IsA("PartOperation") and src.UsePartColor,
	}
	return proxy, look, src.Name
end

local function runAll(jobs)
	local pending = #jobs
	for _, job in jobs do
		task.spawn(function()
			local ok, err = pcall(job)
			if not ok then warn("[BuildingFX] geometry failed: " .. tostring(err)) end
			pending -= 1
		end)
	end
	while pending > 0 do task.wait() end
end

local function removedPieces(proxy, cutters, specs, i)
	local pieces = GeometryService:IntersectAsync(proxy, { cutters[i] }, PIECE_OPTIONS)
	if i == 1 or specs[i].disjoint then return pieces end
	local earlier = table.move(cutters, 1, i - 1, 1, {})
	local result = {}
	for _, piece in pieces do
		for _, trimmed in GeometryService:SubtractAsync(piece, earlier, PIECE_OPTIONS) do
			table.insert(result, trimmed)
		end
		piece:Destroy()
	end
	return result
end

local function fadeChunk(piece)
	if not piece.Parent then return end
	piece.Anchored, piece.CanCollide = true, false
	TweenService:Create(piece, TweenInfo.new(CHUNK_FADE), { Transparency = 1 }):Play()
	Debris:AddItem(piece, CHUNK_FADE)
end

local function clearChunks(s)
	for _, piece in s.chunks do
		local i = table.find(chunkQueue, piece)
		if i then
			table.remove(chunkQueue, i)
			fadeChunk(piece)
		end
	end
	table.clear(s.chunks)
end

local function spawnChunk(s, piece, velocity, spin, ignore)
	if piece.Size.Magnitude < MIN_CHUNK_SIZE then
		piece:Destroy()
		return false
	end
	piece.Name = "CollapseChunk"
	piece.CastShadow = false
	piece.Anchored, piece.CanCollide, piece.CanQuery, piece.CanTouch = false, true, false, false
	pcall(function() piece.CollisionGroup = DEBRIS_GROUP end)
	for _, other in ignore or {} do
		local n = Instance.new("NoCollisionConstraint")
		n.Part0, n.Part1 = piece, other
		n.Parent = piece
	end
	piece.Parent = Workspace
	piece.AssemblyLinearVelocity = velocity
	piece.AssemblyAngularVelocity = spin
	table.insert(s.chunks, piece)
	table.insert(chunkQueue, piece)
	task.delay(CHUNK_SETTLE, function()
		if piece.Parent and piece.AssemblyRootPart == piece and piece.AssemblyLinearVelocity.Magnitude < 2 then
			piece.Anchored = true
		end
	end)
	task.delay(CHUNK_LIFE, function()
		local i = table.find(chunkQueue, piece)
		if i then
			table.remove(chunkQueue, i)
			fadeChunk(piece)
		end
	end)
	while #chunkQueue > MAX_CHUNKS do
		fadeChunk(table.remove(chunkQueue, 1))
	end
	return true
end

local function makeCutters(specs)
	local cutters = {}
	for _, sp in specs do
		local c = Instance.new("Part")
		c.Anchored = true
		c.Size = sp.size
		c.CFrame = sp.cf
		table.insert(cutters, c)
	end
	return cutters
end

local function cutBuilding(s, specs, epoch)
	local jobs = { s.base }
	for _, w in s.windows do
		if #jobs > 3 then break end
		local src = s.cur[w]
		if src ~= false and nearSpecs(src or w, specs, s.offset) then table.insert(jobs, w) end
	end
	local cutters = makeCutters(specs)
	local results, tasks = {}, {}
	for j, orig in jobs do
		local proxy, look, name = restProxy(s, orig)
		if not proxy then continue end
		local r = { orig = orig, proxy = proxy, look = look, name = name, pieces = {} }
		table.insert(results, r)
		table.insert(tasks, function()
			local res = GeometryService:SubtractAsync(proxy, cutters, CARVE_OPTIONS)
			local new = res and res[1]
			if new then
				new.Name = name
				style(new, look)
				new.Anchored, new.CanCollide, new.CanQuery, new.CanTouch = true, false, false, false
				for i = 2, #res do res[i]:Destroy() end
			end
			r.new, r.cut = new, true
		end)
		if j <= 2 then
			for i = 1, #cutters do
				table.insert(tasks, function()
					r.pieces[i] = removedPieces(proxy, cutters, specs, i)
				end)
			end
		end
	end
	runAll(tasks)
	for _, c in cutters do c:Destroy() end
	for _, r in results do r.proxy:Destroy() end

	for _, r in results do
		if r.orig == s.base and r.cut then
			local before = (s.cur[r.orig] or r.orig).Size
			if not r.new or r.new.Size.Magnitude < before.Magnitude * 0.7 then
				if r.new then r.new:Destroy() end
				r.new, r.cut = nil, false
			end
		end
	end

	local stale = s.epoch ~= epoch or not s.base.Parent
	local pieces, applied = {}, false
	for _, r in results do
		if r.cut and not stale then
			swapIn(s, r.orig, r.new)
			applied = true
		elseif r.new then
			r.new:Destroy()
		end
		for i, list in r.pieces do
			for _, piece in list do
				if stale or not r.cut then
					piece:Destroy()
				else
					style(piece, r.look)
					piece.CFrame = s.offset * piece.CFrame
					table.insert(pieces, { part = piece, spec = specs[i] })
				end
			end
		end
	end
	return pieces, applied, jobs
end

local function throwPieces(s, pieces, jobs, speed)
	local ignore = {}
	for i, orig in jobs do
		if i <= 2 then table.insert(ignore, orig) end
	end
	for _, p in pieces do
		local out = s.offset:VectorToWorldSpace(p.spec.out)
		local velocity = out * rand(10, 22) * speed + Vector3.new(rand(-4, 4), rand(2, 10), rand(-4, 4))
		if p.part.Position.Y < s.groundY + 0.5 then
			p.part:Destroy()
		else
			spawnChunk(s, p.part, velocity, Vector3.new(rand(-3, 3), rand(-3, 3), rand(-3, 3)), ignore)
		end
	end
end

local function carve(s, hitPos, mode, frac)
	if carveDisabled or heavy >= MAX_HEAVY then return end
	local final = mode == "final" or mode == "scar" or mode == "rip" or mode == "crumble"
	local beam = mode == "beam"
	if not final then
		if s.carving or carving >= 1 or s.carves >= MAX_CARVES then return end
		if os.clock() - s.lastCarve < (beam and 0.15 or CARVE_COOLDOWN) then return end
		if s.building:GetAttribute("FXState") == "Destroyed" then return end
	end
	local cam = Workspace.CurrentCamera
	if not cam or (cam.CFrame.Position - s.basePos).Magnitude > (final and FRACTURE_DISTANCE or CARVE_DISTANCE) then return end

	s.lastCarve = os.clock()
	local epoch = s.epoch
	local specs = makeSpecs(s, hitPos, mode, frac or 0)
	if not final then s.carving = true; carving += 1 end

	task.spawn(function()
		if final then
			local waited = 0
			while s.carving and waited < 20 do
				task.wait(0.05)
				waited += 1
			end
			if s.epoch ~= epoch or heavy >= MAX_HEAVY + 2 then return end
			s.carving = true
			carving += 1
		end
		heavy += 1
		local ok, pieces, applied, jobs = pcall(cutBuilding, s, specs, epoch)
		heavy -= 1
		carving -= 1
		s.carving = false
		if not ok then
			carveDisabled = true
			warn("[BuildingFX] carve disabled: " .. tostring(pieces))
			return
		end
		if not applied then return end
		s.carves += 1
		throwPieces(s, pieces, jobs, final and 1.3 or 1)

		local smokeOk = (cam.CFrame.Position - s.basePos).Magnitude <= SMOKE_DISTANCE
		local smokeCap = final and MAX_SMOKE + 8 or MAX_SMOKE
		for _, sp in specs do
			if mode == "scar" or mode == "rip" then
				local at = (s.offset * sp.cf).Position
				holeSmoke(s, at + sp.out * 1.5, s.dustScale * 0.9)
				if canExplode(s) then explosionFX(at, explosionScale(s) * (mode == "rip" and 0.8 or 0.6)) end
			elseif mode == "hit" or mode == "beam" then
				holeSmoke(s, (s.offset * sp.cf).Position + sp.out * 1.5, s.dustScale * 0.7)
				if smokeOk then
					smokePuff((s.offset * sp.cf).Position, s.dustScale * (beam and 0.8 or 0.5), beam and 5 or 2.5, beam and 30 or 12, smokeCap)
				end
			elseif smokeOk then
				smokePuff((s.offset * sp.cf).Position, s.dustScale * ((final or beam) and 0.8 or 0.5), final and 4 or beam and 5 or 2.5, final and 28 or beam and 30 or 12, smokeCap)
			end
		end
	end)
end

local function extentAlong(s, direction)
	local cf, size = s.baseCF, s.base.Size
	return math.abs(direction:Dot(cf.XVector)) * size.X
		+ math.abs(direction:Dot(cf.UpVector)) * size.Y
		+ math.abs(direction:Dot(cf.ZVector)) * size.Z
end

local function tunnelSpecs(s, entry, exit)
	local inverse = s.offset:Inverse()
	local a, b = inverse * entry, inverse * exit
	local span = b - a
	if span.Magnitude < 0.5 then return nil end
	local u = span.Unit
	local up = math.abs(u.Y) > 0.98 and Vector3.xAxis or Vector3.yAxis
	local side = u:Cross(up).Unit
	local cross = math.min(extentAlong(s, side), extentAlong(s, side:Cross(u).Unit))
	local r = math.clamp(cross * 0.27, 1.4, 14)
	a -= u * r
	b += u * r
	local length = (b - a).Magnitude
	local count = math.clamp(math.ceil(length / (r * 2.2)), 2, 5)
	local seg = length / count
	local specs, rims = {}, {}
	for i = 1, count do
		local center = a + u * seg * (i - 0.5)
		local frame = CFrame.lookAt(center, center + u, up)
		local mouth = i == 1 or i == count
		local width = r * 2 * (mouth and 1.1 or 1)
		table.insert(specs, {
			cf = frame * CFrame.Angles(0, 0, rand(-0.35, 0.35)),
			size = Vector3.new(width * rand(0.85, 1.1), width * rand(0.85, 1.1), seg),
			out = i == 1 and -u or u,
			disjoint = true,
			mouth = mouth,
		})
		if mouth then
			do
				table.insert(rims, {
					cf = frame * CFrame.Angles(0, 0, rand(0, math.pi * 2)) * CFrame.new(0, r * rand(0.8, 1), 0) * CFrame.Angles(0, 0, rand(-0.6, 0.6)),
					size = Vector3.new(r * rand(0.4, 0.6), r * rand(0.5, 0.8), seg * 0.9),
					out = i == 1 and -u or u,
				})
			end
		end
	end
	for _, rim in rims do table.insert(specs, rim) end
	return specs
end

local function tunnel(s, entry, exit)
	if carveDisabled or heavy >= MAX_HEAVY or s.tunnels >= MAX_TUNNELS then return end
	local cam = Workspace.CurrentCamera
	if not cam or (cam.CFrame.Position - s.basePos).Magnitude > TUNNEL_DISTANCE then return end
	local epoch = s.epoch
	s.tunnels += 1
	task.spawn(function()
		local deadline = os.clock() + 2
		while (s.carving or carving >= 3) and os.clock() < deadline do task.wait() end
		if s.carving or s.epoch ~= epoch or not s.base.Parent then return end
		if s.building:GetAttribute("FXState") == "Destroyed" then return end
		local specs = tunnelSpecs(s, entry, exit)
		if not specs then return end
		s.carving = true
		carving += 1
		heavy += 1
		local ok, pieces, applied, jobs = pcall(cutBuilding, s, specs, epoch)
		heavy -= 1
		carving -= 1
		s.carving = false
		if not ok then
			warn("[BuildingFX] tunnel failed: " .. tostring(pieces))
			return
		end
		if not applied then return end
		throwPieces(s, pieces, jobs, 2)
		for _, sp in specs do
			if sp.mouth then
				holeSmoke(s, (s.offset * sp.cf).Position + sp.out * 1.5, s.dustScale * 0.9)
				smokePuff((s.offset * sp.cf).Position, s.dustScale * 0.8, 5, 30, MAX_SMOKE + 6)
			end
		end
	end)
end

local function fractureCells(cf, size)
	local h = size / 2
	local pad = 4
	local layers = math.clamp(math.floor(size.Y / math.max(math.min(size.X, size.Z) * 0.6, 12) + 0.5), 2, 3)
	local cells = {}
	local low = -h.Y - pad
	for layer = 1, layers do
		local share = layer == 1 and 0.2 or 0.2 + 0.8 * (layer - 1 + rand(-0.15, 0.15)) / (layers - 1)
		local high = layer == layers and h.Y + pad or -h.Y + size.Y * share
		local splitX, splitZ = h.X * rand(-0.3, 0.3), h.Z * rand(-0.3, 0.3)
		for _, x in { { -h.X - pad, splitX }, { splitX, h.X + pad } } do
			for _, z in { { -h.Z - pad, splitZ }, { splitZ, h.Z + pad } } do
				table.insert(cells, {
					cf = cf * CFrame.new((x[1] + x[2]) / 2, (low + high) / 2, (z[1] + z[2]) / 2),
					size = Vector3.new(x[2] - x[1], high - low, z[2] - z[1]),
					layer = layer,
					disjoint = true,
				})
			end
		end
		low = high
	end
	return cells
end

local function prepareFracture(s, epoch)
	local jobs = { s.base }
	for _, w in s.windows do
		if #jobs > 1 then break end
		table.insert(jobs, w)
	end
	local proxies = {}
	for _, orig in jobs do
		local proxy, look = restProxy(s, orig)
		if proxy then table.insert(proxies, { orig = orig, proxy = proxy, look = look }) end
	end
	if not proxies[1] or proxies[1].orig ~= s.base then return nil end

	local cells = fractureCells(proxies[1].proxy.CFrame, proxies[1].proxy.Size)
	local cutters = makeCutters(cells)
	local tasks = {}
	for i, cell in cells do
		cell.groups = {}
		for j, p in proxies do
			table.insert(tasks, function()
				cell.groups[j] = GeometryService:IntersectAsync(p.proxy, { cutters[i] }, PIECE_OPTIONS)
			end)
		end
	end
	runAll(tasks)

	local solid = 0
	for _, cell in cells do
		for j, list in cell.groups do
			for _, piece in list do
				style(piece, proxies[j].look)
				if j == 1 then solid += 1 end
			end
		end
	end
	for _, c in cutters do c:Destroy() end
	for _, p in proxies do p.proxy:Destroy() end
	if solid == 0 or s.epoch ~= epoch or not s.base.Parent then
		for _, cell in cells do
			for _, list in cell.groups do
				for _, piece in list do piece:Destroy() end
			end
		end
		return nil
	end
	return cells
end

local function hideBuilding(s)
	for orig, idx in s.slot do
		local cur = s.cur[orig]
		if cur then cur:Destroy() end
		if not s.hid[orig] then
			s.hid[orig] = orig.Transparency
			orig.Transparency = 1
		end
		s.parts[idx] = orig
		s.cur[orig] = false
		replaced[orig] = nil
		for _, d in orig:GetChildren() do
			if d:IsA("Decal") then
				s.decals[d] = s.decals[d] or d.Transparency
				d.Transparency = 1
			end
		end
	end
end

local function releaseFracture(s, cells, direction)
	local offset = s.offset
	hideBuilding(s)
	local lean = Vector3.new(math.cos(direction), 0, math.sin(direction))
	local center = Vector3.new(s.basePos.X, s.pivot.Y, s.basePos.Z)
	for _, cell in cells do
		local root = nil
		local at = (offset * cell.cf).Position
		local out = Vector3.new(at.X - center.X, 0, at.Z - center.Z)
		out = out.Magnitude < 0.1 and lean or out.Unit
		local velocity = out * rand(3, 9) + lean * cell.layer * rand(2, 5) + Vector3.new(0, rand(-8, -1), 0)
		local spin = Vector3.new(rand(-1, 1), rand(-0.5, 0.5), rand(-1, 1))
		local extras = {}
		for j = 1, 3 do
			for _, piece in cell.groups[j] or {} do
				piece.CFrame = offset * piece.CFrame
				local grounded = cell.layer == 1 or piece.Position.Y - piece.Size.Y / 2 < s.groundY + 0.5
				if j > 1 then
					table.insert(extras, piece)
				elseif spawnChunk(s, piece, velocity, spin) then
					if grounded then
						piece.Anchored = true
						piece.AssemblyLinearVelocity = Vector3.zero
						piece.AssemblyAngularVelocity = Vector3.zero
					end
					root = root or piece
				end
			end
		end
		for _, piece in extras do
			if root and spawnChunk(s, piece, velocity, spin) then
				piece.CanCollide, piece.Massless = false, true
				local weld = Instance.new("WeldConstraint")
				weld.Part0, weld.Part1 = root, piece
				weld.Parent = piece
			elseif not root then
				piece:Destroy()
			end
		end
	end
end

local function restoreCarves(s)
	for orig, cur in s.cur do
		if cur then cur:Destroy() end
		local idx = s.slot[orig]
		s.parts[idx] = orig
		s.origCFs[idx] = s.origCFs0[idx]
		if s.hid[orig] then orig.Transparency = s.hid[orig] end
		replaced[orig] = nil
	end
	for d, transparency in s.decals do d.Transparency = transparency end
	s.cur, s.hid, s.decals = {}, {}, {}
	s.carves = 0
	s.tunnels = 0
end

local flickerToken = setmetatable({}, { __mode = "k" })

local function flickerWindow(window, duration, litColor, material, color)
	local key = window
	flickerToken[key] = (flickerToken[key] or 0) + 1
	local mine = flickerToken[key]
	task.spawn(function()
		local stop = os.clock() + duration
		while flickerToken[key] == mine and key.Parent and os.clock() < stop do
			local w = replaced[key] or key
			w.Material = Enum.Material.Neon
			w.Color = math.random() < 0.5 and litColor or DARK
			task.wait(0.03 + math.random() * 0.09)
		end
		if flickerToken[key] ~= mine or not key.Parent then return end
		local w = replaced[key] or key
		w.Material, w.Color = material, color
	end)
end

local function scarBuilding(s, epoch)
	task.spawn(function()
		for _ = 1, SCAR_HOLES do
			if s.epoch ~= epoch or not s.base.Parent then return end
			carve(s, nil, "scar", 0)
			task.wait(SCAR_STEP)
		end
		s.scarred = true
	end)
end

local function crumbleBuilding(s, epoch, duration)
	task.spawn(function()
		local steps = 3
		for _ = 1, steps do
			if s.epoch ~= epoch or not s.base.Parent then return end
			carve(s, nil, "crumble", 0)
			task.wait(duration / steps)
		end
	end)
end

local function ripBuilding(s, count)
	local epoch = s.epoch
	task.spawn(function()
		for _ = 1, count do
			if s.epoch ~= epoch or not s.base.Parent then return end
			carve(s, nil, "rip", 0)
			task.wait(0.45)
		end
	end)
end

local handlers = {}

handlers.Sound = function(building)
	local base = building and building:FindFirstChild("BuildingBase")
	if base and nearCamera(base.Position) then playHitSound(base) end
end

handlers.Hit = function(building, hp)
	local s = getState(building)
	if not s then return end
	addJolt(s, 1 + (100 - math.max(hp or 0, 0)) / 60, 0.45)
	dust(s, 6, 1)
end

handlers.Tunnel = function(building, entry, exit)
	local s = getState(building)
	if not s or typeof(entry) ~= "Vector3" or typeof(exit) ~= "Vector3" then return end
	local span = s.topY - s.pivot.Y
	local mid = math.clamp((entry.Y + exit.Y) / 2, s.pivot.Y + span * 0.3, s.topY - span * 0.15)
	s.caveY = s.caveY and math.min(s.caveY, mid) or mid
	if canExplode(s) then
		explosionFX(entry, explosionScale(s) * 0.7)
		explosionFX(exit, explosionScale(s) * 0.9)
	end
	addJolt(s, 1.6, 0.5)
	if s.base:IsA("PartOperation") then tunnel(s, entry, exit) end
end

handlers.Carve = function(building, hitPos, isBeam, hp, pierced)
	local s = getState(building)
	if s and isBeam == true and canExplode(s) and os.clock() - s.lastBoom >= BEAM_BOOM_INTERVAL then
		s.lastBoom = os.clock()
		local frac = math.clamp(1 - (hp or 100) / 100, 0, 1)
		local scale = explosionScale(s) * (0.4 + 0.5 * frac)
		local at = typeof(hitPos) == "Vector3" and hitPos or buildingPoint(s, rand(0.2, 0.9))
		explosionFX(at, scale)
		if frac > 0.5 then
			explosionFX(at + Vector3.new(rand(-1, 1), rand(-1, 1), rand(-1, 1)) * scale * 12, scale * 0.7)
		end
	end
	if carveDisabled or pierced then return end
	if not s or not s.base:IsA("PartOperation") then return end
	carve(s, typeof(hitPos) == "Vector3" and hitPos or nil, isBeam == true and "beam" or "hit", math.clamp(1 - (hp or 100) / 100, 0, 1))
end

handlers.Half = function(building, fraction, angle, direction)
	local s = getState(building)
	if not s then return end
	addJolt(s, 0.8, 0.4)
	dust(s, 25, 2)
	ripBuilding(s, 3)
end

handlers.Destroy = function(building, direction, angle, useBaseSound, byBeam)
	local s = getState(building)
	if not s then return end
	s.epoch += 1
	local epoch = s.epoch
	s.collapsing = true
	setLeftovers(s, "original")

	local sound = s.base:FindFirstChildOfClass("Sound")
	if useBaseSound and sound and soundReady("base") then
		sound.Volume = 10
		sound.PlaybackSpeed = pitchVar(PITCH_VARIANCE_COLLAPSE)
		sound:Play()
	elseif nearCamera(s.pivot) then
		playOneShot(s.base, SFX_COLLAPSE, SFX_COLLAPSE_VOLUME, 12, pitchVar(PITCH_VARIANCE_COLLAPSE))
	end
	if byBeam and nearCamera(s.pivot) then
		playOneShot(s.base, SFX_BEAM_DESTROY, SFX_BEAM_DESTROY_VOLUME, 12, pitchVar(PITCH_VARIANCE_BEAM_DESTROY))
	end

	clearHoleSmoke(s)
	startAnim(s, s.pose.sink, s.pose.tx, s.pose.tz, RUMBLE_TIME, 1, easeLinear)
	dust(s, 30, 3)
	explosionFX(buildingPoint(s, rand(0.3, 0.9)), explosionScale(s) * 0.5)

	task.delay(RUMBLE_TIME, function()
		if s.epoch ~= epoch or not s.base.Parent then return end
		dust(s, 40, 4)
		ripBuilding(s, 2)
		startAnim(s, s.base.Size.Y * STUB_SINK, angle * STUB_TILT * math.cos(direction), angle * STUB_TILT * math.sin(direction), COLLAPSE_TIME, 1.2, easeCollapse, easeTilt)
		collapseDust(s, COLLAPSE_TIME, 1)
		if byBeam then
			s.caveY = s.caveY or (s.pivot.Y + (s.topY - s.pivot.Y) * 0.55)
			s.caveDrop = (s.topY - s.caveY) * 0.85
			s.caveAmt = 0
			s.caveAnim = { t0 = os.clock(), dur = COLLAPSE_TIME * 0.7 }
			activate(s)
		end
		collapseExplosions(s, COLLAPSE_TIME, 22, epoch, 1.15)
		crumbleBuilding(s, epoch, COLLAPSE_TIME)
		task.delay(COLLAPSE_TIME + 0.3, function()
			if s.epoch ~= epoch or not s.base.Parent then return end
			s.collapsing = false
			dust(s, 80, 5)
			addJolt(s, 1.5, 0.6)
			scarBuilding(s, epoch)
		end)
	end)
end

handlers.Respawn = function(building)
	local s = getState(building)
	if not s then return end
	s.epoch += 1
	s.dustToken += 1
	clearChunks(s)
	clearHoleSmoke(s)
	s.scarred = false
	s.collapsing = false
	s.caveY, s.caveAmt, s.caveDrop, s.caveAnim = nil, 0, 0, nil
	restoreCarves(s)
	setLeftovers(s, "original")
	setPose(s, 0, 0, 0)
	local sound = s.base:FindFirstChildOfClass("Sound")
	if sound then sound:Stop() end
end

handlers.WindowFlicker = function(window, duration, litColor, material, color)
	if typeof(window) ~= "Instance" or not window:IsA("BasePart") or not window.Parent then return end
	if not nearCamera(window.Position) then return end
	flickerWindow(window, duration, litColor, material, color)
end

handlers.Flicker = function(building, windows)
	local base = building and building:FindFirstChild("BuildingBase")
	if not base or not nearCamera(base.Position) then return end
	playOneShot(base, SFX_FLICKER, SFX_FLICKER_VOLUME, 4)
	for _, entry in windows do
		local window = entry[1]
		if window and window.Parent then
			flickerWindow(window, entry[2], entry[5], entry[3], entry[4])
		end
	end
end

remote.OnClientEvent:Connect(function(kind, ...)
	local handler = handlers[kind]
	if not handler then return end
	local ok, err = pcall(handler, ...)
	if not ok then warn("[BuildingFX] " .. tostring(kind) .. " failed: " .. tostring(err)) end
end)

local function snapToServerState(building)
	local state = building:GetAttribute("FXState")
	if state ~= "Half" and state ~= "Destroyed" then return end
	if states[building] then return end
	local s = getState(building)
	if not s then return end
	local angle = building:GetAttribute("FXAng") or 0
	local direction = building:GetAttribute("FXDir") or 0
	local fraction = state == "Destroyed" and 1 or (building:GetAttribute("FXFrac") or 0.5)
	if state == "Destroyed" then
		setPose(s, s.base.Size.Y * STUB_SINK, angle * STUB_TILT * math.cos(direction), angle * STUB_TILT * math.sin(direction))
		scarBuilding(s, s.epoch)
	else
		ripBuilding(s, 2)
	end
end

local function track(inst)
	if tracked[inst] or not inst:IsA("Model") or not inst.Name:lower():find("building") then return end
	if not inst:FindFirstChild("BuildingBase") then return end
	tracked[inst] = true
	snapToServerState(inst)
end

task.spawn(function()
	local map = Workspace:WaitForChild("Map")
	for _, d in map:GetDescendants() do track(d) end
	map.DescendantAdded:Connect(function(d)
		if d:IsA("Model") then
			task.wait(0.1)
			track(d)
		end
	end)
end)