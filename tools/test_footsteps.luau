local fs = require("@lune/fs")
local luau = require("@lune/luau")
local src = fs.readFile("EditedScripts/StarterPlayer/StarterPlayerScripts/FootstepFX.client.lua")
local body = src:match("%-%-%[%[LOGIC_BEGIN%]%](.-)%-%-%[%[LOGIC_END%]%]")
assert(body, "logic markers missing")
local L = luau.load(body .. "\nreturn { newFoot = newFoot, updateFoot = updateFoot }")()

local function run(S, frames, hs)
	local f = L.newFoot(S)
	local events, drag = {}, 0
	local t = 0
	for i, gap in frames do
		t += 1 / 60
		local e, inten, _, d = L.updateFoot(f, gap, type(hs) == "function" and hs(i) or hs or 0, t, 1 / 60)
		if e then table.insert(events, { e, inten, i }) end
		if d then drag += 1 end
	end
	return events, drag
end

local function seq(n, fn) local t = {} for i = 1, n do t[i] = fn(i) end return t end
local failed = 0
local function check(name, ok) print((ok and "PASS " or "FAIL ") .. name) if not ok then failed += 1 end end

-- A: normal stride landing -> exactly one step
local ev = run(4, seq(40, function(i) local p = math.clamp(i / 18, 0, 1) return 3 * (1 - p) ^ 2 end), 3)
check("normal landing = 1 step", #ev == 1 and ev[1][1] == "step")

-- B: slight lift while dragging, then re-plant -> still produces an event
local ev2 = run(4, seq(30, function(i) if i <= 5 then return 0.05 elseif i <= 14 then return 0.05 + 0.65 * (i - 5) / 9 else return math.max(0.05, 0.7 - 0.65 * (i - 14) / 6) end end), 8)
check("slight lift then re-plant = event", #ev2 == 1)

-- C: jitter at ground -> nothing
local ev3 = run(4, seq(60, function(i) return 0.15 + 0.05 * math.sin(i * 1.7) end), 0)
check("ground jitter = no events", #ev3 == 0)

-- D: sliding near ground -> drag flagged, no step
local ev4, drag = run(4, seq(40, function() return 0.2 end), 10)
check("dragging flagged, no step", #ev4 == 0 and drag == 40)

-- E: hovering around the threshold after a step -> no double trigger
local f = L.newFoot(4)
local t, count = 0, 0
for _, g in { 3, 2.4, 1.6, 0.8, 0.2, 0.3, 0.2, 0.32, 0.22, 0.3, 0.2 } do
	t += 1 / 60
	if L.updateFoot(f, g, 2, t, 1 / 60) then count += 1 end
end
check("no double trigger at threshold", count == 1)

-- F: very slow settle -> no event
local ev6 = run(4, seq(120, function(i) return math.max(0, 2 - i * 0.0167) end), 0)
check("slow settle = no event", #ev6 == 0)

if failed > 0 then require("@lune/process").exit(1) end
