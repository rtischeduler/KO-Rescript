local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local SHIELD_DURATION = 6
local FADE_TIME = 1.2
local START_FREQUENCY = 0.5
local END_FREQUENCY = 10
local BASE_TRANSPARENCY = 0.45
local FLICKER_DEPTH = 0.3
local WHITE = Color3.fromRGB(255, 255, 255)
local SOFT_ORANGE = Color3.fromRGB(255, 190, 130)

local activeShields = setmetatable({}, { __mode = "k" })

local function getBounds(character)
	local ok, cf, size = pcall(function()
		return character:GetBoundingBox()
	end)
	if ok and cf and size then
		return cf, size
	end
	return nil, nil
end

local function endShield(character)
	local shield = activeShields[character]
	if not shield then return end
	activeShields[character] = nil
	if shield.renderConn then shield.renderConn:Disconnect() end
	if shield.healthConn then shield.healthConn:Disconnect() end
	if shield.ancestryConn then shield.ancestryConn:Disconnect() end
	if shield.part and shield.part.Parent then shield.part:Destroy() end
	if character and character.Parent then
		character:SetAttribute("SpawnShield", nil)
	end
end

local function startShield(character)
	if activeShields[character] then
		endShield(character)
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 10)
	local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", 10)
	if not humanoid or not root or not character.Parent then return end
	if humanoid.Health <= 0 then return end

	local part = Instance.new("Part")
	part.Name = "SpawnShield"
	part.Shape = Enum.PartType.Ball
	part.Material = Enum.Material.ForceField
	part.Color = WHITE
	part.Transparency = BASE_TRANSPARENCY
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Massless = true

	local cf, size = getBounds(character)
	if cf and size then
		local diameter = math.max(size.Magnitude * 1.05, 6)
		part.Size = Vector3.new(diameter, diameter, diameter)
		part.CFrame = cf
	else
		part.Size = Vector3.new(12, 12, 12)
		part.CFrame = root.CFrame
	end
	part.Parent = Workspace

	local lastHealth = humanoid.Health
	local shield = { part = part }
	activeShields[character] = shield

	character:SetAttribute("SpawnShield", true)

	shield.healthConn = humanoid.HealthChanged:Connect(function(newHealth)
		if newHealth < lastHealth then
			humanoid.Health = lastHealth
		else
			lastHealth = newHealth
		end
	end)

	shield.ancestryConn = character.AncestryChanged:Connect(function(_, parent)
		if not parent then
			endShield(character)
		end
	end)

	local startTime = os.clock()
	local lastFrame = startTime
	local phase = 0
	local shieldBodyTime = SHIELD_DURATION - FADE_TIME

	shield.renderConn = RunService.Heartbeat:Connect(function()
		if not character.Parent or not root.Parent or humanoid.Health <= 0 then
			endShield(character)
			return
		end

		local now = os.clock()
		local dt = now - lastFrame
		lastFrame = now
		local elapsed = now - startTime

		if elapsed >= SHIELD_DURATION then
			endShield(character)
			return
		end

		local progress = math.clamp(elapsed / shieldBodyTime, 0, 1)
		local frequency = START_FREQUENCY + (END_FREQUENCY - START_FREQUENCY) * progress * progress
		phase += dt * frequency * math.pi * 2

		local wave = (math.sin(phase) + 1) / 2
		part.Color = WHITE:Lerp(SOFT_ORANGE, wave)

		local flicker = FLICKER_DEPTH * progress * (1 - wave)
		local transparency = BASE_TRANSPARENCY + flicker
		if elapsed > shieldBodyTime then
			local fade = (elapsed - shieldBodyTime) / FADE_TIME
			transparency = transparency + (1 - transparency) * math.clamp(fade, 0, 1)
		end
		part.Transparency = transparency

		local boundsCF, boundsSize = getBounds(character)
		if boundsCF and boundsSize then
			local diameter = math.max(boundsSize.Magnitude * 1.05, 6)
			part.Size = Vector3.new(diameter, diameter, diameter)
			part.CFrame = boundsCF
		else
			part.CFrame = root.CFrame
		end
	end)
end

local function onCharacterAdded(character)
	task.spawn(startShield, character)
end

local function onPlayerAdded(player)
	player.CharacterAdded:Connect(onCharacterAdded)
	if player.Character then
		onCharacterAdded(player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	onPlayerAdded(player)
end
