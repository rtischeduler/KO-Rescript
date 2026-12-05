-- ModelRow: paste into the Roblox Studio COMMAND BAR (View > Command Bar), edit mode or Play.
-- Default: pulls ONLY the Models inside Lighting.Models into one straight row in front of you,
-- each with a name label, and prints what was placed. Errors (and changes nothing) if
-- Lighting.Models does not exist in the place you run it in.
-- Re-running removes the previous row first. To remove it by hand: workspace.ModelRow:Destroy()

---------------------------------------------------------------- CONFIG
local ALL_FROM = "Lighting.Models" -- place EVERY Model in this container; set to nil to use the MODELS list below
local INTO_FOLDERS = true -- also take Models inside Folders that are inside ALL_FROM

local MODELS = { -- used only when ALL_FROM = nil
	-- bare names are searched in SOURCES below (first match wins, case-insensitive).
	-- Use a full path to pick exactly one, e.g. "Lighting.KaijusUnused.Mothra".
	"GODZILLA 2014",
	"HEISEI GODZILLA",
	"KING GHIDORAH",
	"MOTHRA",
	"KIRYU",
}

local SOURCES = { -- where bare names are searched (all descendants)
	"ServerStorage/Kaijus",
	"Lighting/KaijusUnused",
	"ServerStorage",
	"ReplicatedStorage",
	"Lighting",
}

local DISTANCE = 150 -- studs in front of you to the middle of the row
local GAP = 12 -- empty space between models
local FACE_YOU = true -- turn each model so its front (-Z) faces you
local SNAP_TO_GROUND = true -- drop the row onto whatever is below it
local LABELS = true
local LIST_AVAILABLE = false -- true: also print every model name found in SOURCES
----------------------------------------------------------------

local Players = game:GetService("Players")
local ChangeHistoryService = game:GetService("ChangeHistoryService")

local function norm(name)
	return (name:lower():gsub("^%s+", ""):gsub("%s+$", ""))
end

-- exact match first, then case/space-insensitive (names like "Peak " have stray spaces)
local function child(parent, name)
	local exact = parent:FindFirstChild(name)
	if exact then return exact end
	local want = norm(name)
	for _, c in parent:GetChildren() do
		if norm(c.Name) == want then return c end
	end
end

-- paths may use dots (Lighting.Models) or slashes (Lighting/Models); slashes win if both appear,
-- which lets a name that contains a dot work: "Lighting/Shock4.1"
local function segments(path)
	local sep = path:find("/", 1, true) and "/" or "."
	local out = {}
	for seg in path:gmatch("[^" .. (sep == "." and "%." or sep) .. "]+") do table.insert(out, seg) end
	return out
end

local function resolve(path)
	local cur = game
	for _, seg in segments(path) do
		cur = cur and child(cur, seg)
		if not cur then return nil end
	end
	return cur
end

local function pathOf(inst)
	local parts = {}
	while inst and inst ~= game do
		table.insert(parts, 1, inst.Name)
		inst = inst.Parent
	end
	return table.concat(parts, "/")
end

-- shown when ALL_FROM is missing: what is in its parent, and anything named like its last segment
local function explainMissing(path)
	local segs = segments(path)
	local last = segs[#segs]
	table.remove(segs)
	local parentPath = #segs > 0 and table.concat(segs, "/") or nil
	local parent = parentPath and resolve(parentPath) or game
	local lines = { ("%s not found in this place."):format(path) }
	if parent then
		local kids = {}
		for _, c in parent:GetChildren() do table.insert(kids, ("%s [%s]"):format(c.Name, c.ClassName)) end
		table.insert(lines, ("Children of %s: %s"):format(parentPath or "game", #kids > 0 and table.concat(kids, ", ") or "(none)"))
	end
	local needle = norm(last or path)
	local hits = {}
	for _, svc in { "Lighting", "ServerStorage", "ReplicatedStorage", "ReplicatedFirst", "Workspace", "StarterPack" } do
		local root = game:FindFirstChild(svc)
		if root then
			for _, d in root:GetDescendants() do
				if norm(d.Name):find(needle, 1, true) then
					table.insert(hits, ("%s [%s]"):format(pathOf(d), d.ClassName))
					if #hits >= 25 then break end
				end
			end
		end
	end
	table.insert(lines, #hits > 0 and ("Instances named like '%s': %s"):format(last or path, table.concat(hits, ", "))
		or ("No instance named like '%s' found in Lighting/ServerStorage/ReplicatedStorage/ReplicatedFirst/Workspace/StarterPack."):format(last or path))
	table.insert(lines, "Set ALL_FROM to the right path (or run in the place/session that has it) and run again.")
	return table.concat(lines, "\n")
end

local function findByName(name)
	local lower = name:lower()
	for _, srcPath in SOURCES do
		local src = resolve(srcPath)
		if src then
			for _, child in src:GetChildren() do
				if child:IsA("Model") and child.Name:lower() == lower then return child end
			end
			for _, d in src:GetDescendants() do
				if d:IsA("Model") and d.Name:lower() == lower then return d end
			end
		end
	end
end

local function find(entry)
	if entry:find("/", 1, true) or entry:find(".", 1, true) and resolve(entry) then
		local inst = resolve(entry)
		return inst and inst:IsA("Model") and inst or nil
	end
	return findByName(entry)
end

-- where you are + which way you're looking
local origin, look
local player = Players.LocalPlayer or Players:GetPlayers()[1]
local hrp = player and player.Character and player.Character:FindFirstChild("HumanoidRootPart")
if hrp then
	origin, look = hrp.Position, hrp.CFrame.LookVector
else
	local cam = workspace.CurrentCamera
	origin, look = cam.CFrame.Position, cam.CFrame.LookVector
end
look = Vector3.new(look.X, 0, look.Z)
look = look.Magnitude > 0.01 and look.Unit or Vector3.new(0, 0, -1)
local right = look:Cross(Vector3.yAxis)

-- gather the models
local entries = {}
if ALL_FROM then
	local folder = resolve(ALL_FROM)
	if not folder then
		error(explainMissing(ALL_FROM), 0)
	end
	for _, c in folder:GetChildren() do
		if c:IsA("Model") then
			table.insert(entries, { label = c.Name, model = c })
		elseif INTO_FOLDERS and c:IsA("Folder") then
			for _, m in c:GetChildren() do
				if m:IsA("Model") then table.insert(entries, { label = c.Name .. "/" .. m.Name, model = m }) end
			end
		end
	end
else
	for _, name in MODELS do
		table.insert(entries, { label = name, model = find(name) })
	end
end

local old = workspace:FindFirstChild("ModelRow")
if old then old:Destroy() end
local row = Instance.new("Folder")
row.Name = "ModelRow"

local placed, missing = {}, {}
local clones = {}
for _, e in entries do
	if e.model then
		local clone = e.model:Clone()
		for _, d in clone:GetDescendants() do
			if d:IsA("BaseScript") then d.Disabled = true end -- keep scripts from running
			if d:IsA("BasePart") then d.Anchored = true end
		end
		local _, size = clone:GetBoundingBox()
		table.insert(clones, { clone = clone, name = e.label, width = math.max(size.X, size.Z) })
		table.insert(placed, e.label)
	else
		table.insert(missing, e.label)
	end
end

-- lay out along the row, centred on the middle point
local total = 0
for _, c in clones do total += c.width end
total += GAP * math.max(#clones - 1, 0)
local center = origin + look * DISTANCE
local cursor = -total / 2

local rayParams = RaycastParams.new()
rayParams.FilterDescendantsInstances = { row, player and player.Character or nil }
rayParams.FilterType = Enum.RaycastFilterType.Exclude

for _, c in clones do
	local offset = cursor + c.width / 2
	cursor += c.width + GAP
	local pos = center + right * offset
	local groundY = origin.Y
	if SNAP_TO_GROUND then
		local hit = workspace:Raycast(pos + Vector3.new(0, 500, 0), Vector3.new(0, -1500, 0), rayParams)
		if hit then groundY = hit.Position.Y end
	end
	c.clone.Parent = row
	local target = FACE_YOU and CFrame.lookAt(pos, Vector3.new(origin.X, pos.Y, origin.Z)) or CFrame.new(pos)
	c.clone:PivotTo(target)
	local bbCF, bbSize = c.clone:GetBoundingBox()
	c.clone:PivotTo(c.clone:GetPivot() + Vector3.new(0, groundY - (bbCF.Position.Y - bbSize.Y / 2), 0))

	if LABELS then
		bbCF, bbSize = c.clone:GetBoundingBox()
		local holder = Instance.new("Part")
		holder.Name = "Label_" .. c.name
		holder.Anchored, holder.CanCollide, holder.CanQuery, holder.CanTouch = true, false, false, false
		holder.Transparency = 1
		holder.Size = Vector3.one
		holder.Position = bbCF.Position + Vector3.new(0, bbSize.Y / 2 + 4, 0)
		holder.Parent = row
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(300, 56)
		gui.AlwaysOnTop = true
		gui.MaxDistance = 100000
		gui.Adornee = holder
		gui.Parent = holder
		local text = Instance.new("TextLabel")
		text.Size = UDim2.fromScale(1, 1)
		text.BackgroundTransparency = 0.4
		text.BackgroundColor3 = Color3.new(0, 0, 0)
		text.TextColor3 = Color3.new(1, 1, 1)
		text.TextScaled = true
		text.Font = Enum.Font.GothamBold
		text.Text = c.name
		text.Parent = gui
	end
end

row.Parent = workspace
pcall(function() ChangeHistoryService:SetWaypoint("ModelRow") end)

print(("ModelRow: placed %d model(s) in a row, %d studs ahead:"):format(#placed, DISTANCE))
for i, n in placed do print(("  %d. %s"):format(i, n)) end
if #missing > 0 then
	warn("Not found (check spelling or use a full path): " .. table.concat(missing, ", "))
end
if LIST_AVAILABLE then
	local names = {}
	for _, srcPath in SOURCES do
		local src = resolve(srcPath)
		if src then
			for _, child in src:GetChildren() do
				if child:IsA("Model") then table.insert(names, srcPath .. "/" .. child.Name) end
			end
		end
	end
	table.sort(names)
	print("Available models:\n  " .. table.concat(names, "\n  "))
end
