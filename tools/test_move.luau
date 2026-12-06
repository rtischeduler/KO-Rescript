local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local mode, path = process.args[1], process.args[2]

if mode == "build" then
	local g = roblox.Instance.new("DataModel")
	local ws, ssa = g:GetService("Workspace"), g:GetService("ServerScriptService")
	g:GetService("Lighting")
	local function model(name, parent)
		local m = roblox.Instance.new("Model")
		m.Name = name
		m.Parent = parent
		local p = roblox.Instance.new("Part")
		p.Parent = m
		return m
	end
	model("HumanKite", ws)
	local fw = roblox.Instance.new("Folder")
	fw.Name = "FinalWarsGojiraRemode;"
	fw.Parent = ws
	model("Inner", fw)
	local map = roblox.Instance.new("Folder")
	map.Name = "Map"
	map.Parent = ws
	model("GodzillaMillenium", map)
	local s = roblox.Instance.new("Script")
	s.Source = 'local k = workspace.Map.GodzillaMillenium\nlocal x = "HumanKite"'
	s.Parent = ssa
	fs.writeFile(path, roblox.serializePlace(g))
else
	local g = roblox.deserializePlace(fs.readFile(path))
	local ws, li = g:GetService("Workspace"), g:GetService("Lighting")
	local inc = li:FindFirstChild("Incomplete")
	local function names(p)
		local t = {}
		for _, c in p:GetChildren() do table.insert(t, c.Name) end
		table.sort(t)
		return table.concat(t, ",")
	end
	print("workspace:", names(ws))
	print("map:", names(ws:FindFirstChild("Map")))
	print("incomplete:", inc and names(inc) or "none")
	local ok = inc ~= nil and ws:FindFirstChild("HumanKite") == nil and ws.Map:FindFirstChild("GodzillaMillenium") ~= nil
		and inc:FindFirstChild("HumanKite") ~= nil and #inc:FindFirstChild("HumanKite"):GetChildren() == 1
	print(ok and "PASS" or "FAIL")
	if not ok then process.exit(1) end
end
