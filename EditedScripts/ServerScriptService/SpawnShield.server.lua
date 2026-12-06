local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local SHIELD_DURATION = 15
local FADE_TIME = 2
local BREAK_FADE_TIME = 1
local START_FREQUENCY = 0.5
local END_FREQUENCY = 10
local BASE_FILL_TRANSPARENCY = 0.55
local BASE_OUTLINE_TRANSPARENCY = 0.1
local FLICKER_DEPTH = 0.35
local WHITE = Color3.fromRGB(255, 255, 255)
local SOFT_ORANGE = Color3.fromRGB(255, 190, 130)

local activeShields = setmetatable({}, { __mode = "k" })

local function endShield(character)
	local shield = activeShields[character]
	if not shield then return end
	activeShields[character] = nil
	if shield.renderConn then shield.renderConn:Disconnect() end
	if shield.healthConn then shield.healthConn:Disconnect() end
	if shield.ancestryConn then shield.ancestryConn:Disconnect() end
	if shield.attackConn then shield.attackConn:Disconnect() end
	if shield.highlight and shield.highlight.Parent then shield.highlight:Destroy() end
	if character and character.Parent then
		character:SetAttribute("SpawnShield", nil)
		character:SetAttribute("SpawnShieldBreak", nil)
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

	local highlight = Instance.new("Highlight")
	highlight.Name = "SpawnShieldHighlight"
	highlight.Adornee = character
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.FillColor = WHITE
	highlight.OutlineColor = WHITE
	highlight.FillTransparency = BASE_FILL_TRANSPARENCY
	highlight.OutlineTransparency = BASE_OUTLINE_TRANSPARENCY
	highlight.Parent = character

	if activeShields[character] then
		endShield(character)
	end

	local lastHealth = humanoid.Health
	local shield = { highlight = highlight }
	activeShields[character] = shield

	character:SetAttribute("SpawnShieldBreak", nil)
	character:SetAttribute("SpawnShield", true)

	shield.healthConn = humanoid.HealthChanged:Connect(function(newHealth)
		if not character:GetAttribute("SpawnShield") or activeShields[character] ~= shield then
			lastHealth = newHealth
			return
		end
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

	local breakStart = nil
	local function breakShield()
		if breakStart then return end
		breakStart = os.clock()
		character:SetAttribute("SpawnShield", nil)
		if shield.healthConn then
			shield.healthConn:Disconnect()
			shield.healthConn = nil
		end
	end

	shield.attackConn = character:GetAttributeChangedSignal("SpawnShieldBreak"):Connect(function()
		if character:GetAttribute("SpawnShieldBreak") then
			breakShield()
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

		if breakStart and now - breakStart >= BREAK_FADE_TIME then
			endShield(character)
			return
		end

		if not highlight.Parent then
			highlight.Adornee = character
			highlight.Parent = character
		end

		local progress = math.clamp(elapsed / shieldBodyTime, 0, 1)
		local frequency = START_FREQUENCY + (END_FREQUENCY - START_FREQUENCY) * progress * progress
		phase += dt * frequency * math.pi * 2

		local wave = (math.sin(phase) + 1) / 2
		local mix = math.clamp(wave * 1.5 - 0.25, 0, 1)
		local color = WHITE:Lerp(SOFT_ORANGE, mix)
		highlight.FillColor = color
		highlight.OutlineColor = color

		local flicker = FLICKER_DEPTH * progress * (1 - wave)
		local fillTransparency = BASE_FILL_TRANSPARENCY + flicker
		local outlineTransparency = BASE_OUTLINE_TRANSPARENCY + flicker * 0.6

		local fade = 0
		if breakStart then
			fade = math.clamp((now - breakStart) / BREAK_FADE_TIME, 0, 1)
		elseif elapsed > shieldBodyTime then
			fade = math.clamp((elapsed - shieldBodyTime) / FADE_TIME, 0, 1)
		end
		if fade > 0 then
			fillTransparency = fillTransparency + (1 - fillTransparency) * fade
			outlineTransparency = outlineTransparency + (1 - outlineTransparency) * fade
		end

		highlight.FillTransparency = math.clamp(fillTransparency, 0, 1)
		highlight.OutlineTransparency = math.clamp(outlineTransparency, 0, 1)
	end)
end

local starting = setmetatable({}, { __mode = "k" })

local function onCharacterAdded(character)
	if starting[character] or activeShields[character] then return end
	starting[character] = true
	task.spawn(function()
		startShield(character)
		starting[character] = nil
	end)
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
