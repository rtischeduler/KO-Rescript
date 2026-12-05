-- Names-only dump of the ENTIRE game tree (every instance, every service).
-- Usage: lune run tools/export_names place.rbxl export
-- Writes <outDir>/names.txt as an indented tree, one instance per line: Name [ClassName]
-- Runs of identical childless siblings (same name + class) collapse into one "Name [Class] xN" line.
-- Also writes <outDir>/names-index.txt: one full path per instance-group (easy to grep).

local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")

local inPath = process.args[1]
local outDir = process.args[2] or "export"

local place = roblox.deserializePlace(fs.readFile(inPath))

local function clean(name: string): string
	return (tostring(name):gsub("[\r\n\t]", " "))
end

local tree, index = {}, {}
local total, lines = 0, 0

local function walk(inst, depth: number, path: string)
	local kids = inst:GetChildren()
	local i = 1
	while i <= #kids do
		local c = kids[i]
		local name, class = clean(c.Name), c.ClassName
		local cpath = path == "" and name or (path .. "/" .. name)
		local childless = #c:GetChildren() == 0
		local run = 1
		if childless then
			while i + run <= #kids do
				local n = kids[i + run]
				if n.Name == c.Name and n.ClassName == class and #n:GetChildren() == 0 then
					run += 1
				else
					break
				end
			end
		end
		local suffix = run > 1 and (" x" .. run) or ""
		table.insert(tree, string.rep("  ", depth) .. name .. " [" .. class .. "]" .. suffix)
		table.insert(index, cpath .. " [" .. class .. "]" .. suffix)
		lines += 1
		total += run
		if not childless then
			walk(c, depth + 1, cpath)
		end
		i += run
	end
end

walk(place, 0, "")

fs.writeDir(outDir)
fs.writeFile(outDir .. "/names.txt", table.concat(tree, "\n") .. "\n")
fs.writeFile(outDir .. "/names-index.txt", table.concat(index, "\n") .. "\n")
print(("Names: %d instances in %d lines -> %s/names.txt"):format(total, lines, outDir))
