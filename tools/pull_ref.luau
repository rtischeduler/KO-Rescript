-- Reference asset puller.
-- Usage: lune run tools/pull_ref place.rbxl ref [includeDefaults=1]
--
-- Writes into <outDir>/:
--   particles/<Service>.json   every particle-type instance (ParticleEmitter, Beam, Trail,
--                              Fire, Smoke, Sparkles, Explosion) with all properties + values
--   particles/index.json       flat list of every particle instance found
--   ui/<path>.json             one full property tree per UI root (ScreenGui, BillboardGui,
--                              SurfaceGui, or any loose GuiObject/UI modifier tree)
--   ui/index.json              flat list of every UI root
--   summary.md                 counts

local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local process = require("@lune/process")

local inPath = process.args[1]
local outDir = process.args[2] or "ref"
local includeDefaults = process.args[3] ~= "0"

local place = roblox.deserializePlace(fs.readFile(inPath))
local db = roblox.getReflectionDatabase()

local PARTICLE_CLASSES = {
	ParticleEmitter = true,
	Beam = true,
	Trail = true,
	Fire = true,
	Smoke = true,
	Sparkles = true,
	Explosion = true,
}

local SKIP_PROPS = { Parent = true, Source = true, Name = true, ClassName = true }

local function sanitize(name: string): string
	local s = tostring(name):gsub('[<>:"/\\|?*%c]', "_")
	s = s:gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" or s == "." or s == ".." then s = "_" end
	if #s > 100 then s = s:sub(1, 100) end
	return s
end

local function pathOf(inst): string
	local parts = {}
	local cur = inst
	while cur and cur.Parent do
		table.insert(parts, 1, cur.Name)
		cur = cur.Parent
	end
	return table.concat(parts, "/")
end

local function isA(inst, className: string): boolean
	local ok, res = pcall(function()
		return inst:IsA(className)
	end)
	return ok and res == true
end

-- class -> sorted readable property names + inherited defaults
local classCache = {}
local function classInfo(className: string)
	if classCache[className] then return classCache[className] end
	local names, defaults, seen = {}, {}, {}
	local cur = db:GetClass(className)
	while cur do
		for pname, prop in cur.Properties do
			if not seen[pname] then
				seen[pname] = true
				local scr = tostring(prop.Scriptability)
				if scr ~= "None" and scr ~= "Write" and not SKIP_PROPS[pname] then
					table.insert(names, pname)
				end
			end
		end
		if cur.DefaultProperties then
			for pname, val in cur.DefaultProperties do
				if defaults[pname] == nil then defaults[pname] = val end
			end
		end
		cur = cur.Superclass and db:GetClass(cur.Superclass) or nil
	end
	table.sort(names)
	local info = { names = names, defaults = defaults }
	classCache[className] = info
	return info
end

local function num(n: number): any
	if n ~= n then return "NaN" end
	if n == math.huge then return "Infinity" end
	if n == -math.huge then return "-Infinity" end
	return n
end

local function hex2(n: number): string
	return string.format("%02X", math.clamp(math.round(n * 255), 0, 255))
end

local toJson

local function seqPoints(v, kind: string)
	local out = {}
	local ok = pcall(function()
		for _, k in v.Keypoints do
			if kind == "Color" then
				table.insert(out, {
					Time = num(k.Time),
					Value = toJson(k.Value),
				})
			else
				table.insert(out, {
					Time = num(k.Time),
					Value = num(k.Value),
					Envelope = num(k.Envelope),
				})
			end
		end
	end)
	if not ok then return tostring(v) end
	return out
end

function toJson(v: any): any
	local t = typeof(v)
	if t == "string" then
		if utf8.len(v) == nil then return "[binary " .. #v .. " bytes]" end
		return v
	elseif t == "number" then
		return num(v)
	elseif t == "boolean" then
		return v
	elseif t == "nil" then
		return nil
	elseif t == "Vector3" then
		return { X = num(v.X), Y = num(v.Y), Z = num(v.Z) }
	elseif t == "Vector2" then
		return { X = num(v.X), Y = num(v.Y) }
	elseif t == "Color3" then
		return {
			R = num(v.R),
			G = num(v.G),
			B = num(v.B),
			Hex = "#" .. hex2(v.R) .. hex2(v.G) .. hex2(v.B),
		}
	elseif t == "ColorSequence" then
		return { Type = "ColorSequence", Keypoints = seqPoints(v, "Color") }
	elseif t == "NumberSequence" then
		return { Type = "NumberSequence", Keypoints = seqPoints(v, "Number") }
	elseif t == "NumberRange" then
		return { Min = num(v.Min), Max = num(v.Max) }
	elseif t == "UDim2" then
		return {
			X = { Scale = num(v.X.Scale), Offset = num(v.X.Offset) },
			Y = { Scale = num(v.Y.Scale), Offset = num(v.Y.Offset) },
		}
	elseif t == "UDim" then
		return { Scale = num(v.Scale), Offset = num(v.Offset) }
	elseif t == "Rect" then
		return {
			Min = { X = num(v.Min.X), Y = num(v.Min.Y) },
			Max = { X = num(v.Max.X), Y = num(v.Max.Y) },
		}
	elseif t == "CFrame" then
		local c = { v:GetComponents() }
		for i, x in c do c[i] = num(x) end
		return {
			Position = { c[1], c[2], c[3] },
			Rotation = { c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12] },
		}
	elseif t == "BrickColor" then
		return { Name = v.Name, Number = v.Number }
	elseif t == "Font" then
		local ok, s = pcall(function()
			return { Family = v.Family, Weight = tostring(v.Weight), Style = tostring(v.Style) }
		end)
		return ok and s or tostring(v)
	elseif t == "Instance" then
		return { Ref = pathOf(v) }
	elseif t == "EnumItem" then
		return tostring(v)
	elseif t == "PhysicalProperties"
		or t == "Faces"
		or t == "Axes"
		or t == "Vector3int16"
		or t == "Vector2int16"
		or t == "Region3"
		or t == "Ray"
	then
		return tostring(v)
	else
		local ok, s = pcall(tostring, v)
		return { Type = t, Value = ok and s or "?" }
	end
end

local function sameValue(a: any, b: any): boolean
	if b == nil then return false end
	local ok, res = pcall(function()
		return serde.encode("json", toJson(a)) == serde.encode("json", toJson(b))
	end)
	return ok and res
end

-- properties (all values by default) + attributes + tags for one instance
local function dumpProps(inst)
	local info = classInfo(inst.ClassName)
	local props = {}
	for _, pname in info.names do
		local ok, v = pcall(function()
			return (inst :: any)[pname]
		end)
		if ok and v ~= nil then
			if includeDefaults or not sameValue(v, info.defaults[pname]) then
				props[pname] = toJson(v)
			end
		end
	end
	local okA, attrs = pcall(function()
		return inst:GetAttributes()
	end)
	if okA and attrs and next(attrs) ~= nil then
		local a = {}
		for k, v in attrs do
			a[k] = toJson(v)
		end
		props.__attributes = a
	end
	local okT, tags = pcall(function()
		return inst:GetTags()
	end)
	if okT and tags and #tags > 0 then
		props.__tags = tags
	end
	return props
end

local function isScriptClass(inst): boolean
	local c = inst.ClassName
	return c == "Script" or c == "LocalScript" or c == "ModuleScript"
end

-- full recursive dump (used for UI trees)
local function dumpTree(inst)
	local node = { Name = inst.Name, ClassName = inst.ClassName }
	if isScriptClass(inst) then
		node.Properties = {}
		local ok, src = pcall(function()
			return (inst :: any).Source
		end)
		node.SourceLength = ok and #src or 0
	else
		node.Properties = dumpProps(inst)
	end
	local kids = {}
	for _, c in inst:GetChildren() do
		table.insert(kids, dumpTree(c))
	end
	node.Children = kids
	return node
end

local function isUI(inst): boolean
	return isA(inst, "GuiBase") or isA(inst, "GuiObject") or isA(inst, "UIComponent") or isA(inst, "LayerCollector")
end

-- unique file stem per path
local used = {}
local function uniqueStem(path: string): string
	local base = sanitize((path:gsub("/", "__")))
	local key = base:lower()
	used[key] = (used[key] or 0) + 1
	if used[key] > 1 then return base .. "__" .. used[key] end
	return base
end

fs.writeDir(outDir)
fs.writeDir(outDir .. "/particles")
fs.writeDir(outDir .. "/ui")

local particlesByService: { [string]: { any } } = {}
local particleIndex = {}
local particleCount = 0
local classCounts = {}

local uiIndex = {}
local uiRootCount = 0
local uiDescendantCount = 0

for _, d in place:GetDescendants() do
	if PARTICLE_CLASSES[d.ClassName] then
		local p = pathOf(d)
		local service = p:match("^[^/]+") or "_"
		particlesByService[service] = particlesByService[service] or {}
		local parent = d.Parent
		table.insert(particlesByService[service], {
			path = p,
			class = d.ClassName,
			parentClass = parent and parent.ClassName or nil,
			properties = dumpProps(d),
		})
		table.insert(particleIndex, { path = p, class = d.ClassName })
		classCounts[d.ClassName] = (classCounts[d.ClassName] or 0) + 1
		particleCount += 1
	end

	-- UI root = a UI instance whose parent is not itself UI
	if isUI(d) then
		local parent = d.Parent
		if not (parent and isUI(parent)) then
			local p = pathOf(d)
			local stem = uniqueStem(p)
			local count = #d:GetDescendants()
			fs.writeFile(outDir .. "/ui/" .. stem .. ".json", serde.encode("json", dumpTree(d), true))
			table.insert(uiIndex, { path = p, class = d.ClassName, descendants = count, file = "ui/" .. stem .. ".json" })
			uiRootCount += 1
			uiDescendantCount += count
		end
	end
end

for service, list in particlesByService do
	fs.writeFile(
		outDir .. "/particles/" .. sanitize(service) .. ".json",
		serde.encode("json", { service = service, count = #list, emitters = list }, true)
	)
end
fs.writeFile(outDir .. "/particles/index.json", serde.encode("json", particleIndex, true))
fs.writeFile(outDir .. "/ui/index.json", serde.encode("json", uiIndex, true))

local summary = {
	"# Ref pull",
	"",
	("- Particles: **%d** instances"):format(particleCount),
}
local names = {}
for c in classCounts do
	table.insert(names, c)
end
table.sort(names)
for _, c in names do
	table.insert(summary, ("  - %s: %d"):format(c, classCounts[c]))
end
table.insert(summary, ("- UI roots: **%d** (%d descendants)"):format(uiRootCount, uiDescendantCount))
table.insert(summary, ("- Defaults included: %s"):format(tostring(includeDefaults)))
fs.writeFile(outDir .. "/summary.md", table.concat(summary, "\n") .. "\n")
print(table.concat(summary, "\n"))
