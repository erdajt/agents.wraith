-- crew knows the conversations the user's own one started: their names in the order they came, and what each does.
local M = { root = nil, children = {}, live = {} }

local begun, looked = {}, nil

-- answered hands the result of a query on, or nil and the reason.
local function answered(done)
	return function(ctx)
		if ctx.data.ok then
			done(ctx.data.result)
		else
			done(nil, ctx.data.error)
		end
	end
end
M.answered = answered

-- read takes the list of agents from the saved conversation of the user.
local function read(root, done)
	wraith.sessions.get(
		{ id = root },
		answered(function(saved, problem)
			if saved then
				M.root, M.children = root, saved.children or {}
			end
			done(problem)
		end)
	)
end

-- of calls back once the agents of a conversation of the user are known.
function M.of(root, done)
	if M.root == root then
		done()
	else
		read(root, done)
	end
end

-- add names an agent that was started just now.
function M.add(id, name)
	begun[id] = true
	for _, agent in ipairs(M.children) do
		if agent.id == id then
			return
		end
	end
	M.children[#M.children + 1] = { id = id, name = name }
end

-- woke remembers that an agent was given work since wraith started.
function M.woke(id)
	begun[id] = true
end

-- lost reports whether an agent whose work has no end was cut off, and not merely not heard of yet.
function M.lost(id)
	return not M.live[id] and not begun[id]
end

local function same(a, b)
	return a:lower() == b:lower()
end

-- free is a name no other agent has: the one asked for, numbered when it is taken.
function M.free(name)
	local function taken(candidate)
		for _, agent in ipairs(M.children) do
			if same(agent.name, candidate) then
				return true
			end
		end
		return false
	end

	local candidate, count = name, 1
	while taken(candidate) do
		count = count + 1
		local suffix = " " .. count
		candidate = M.cut(name, 40 - #suffix) .. suffix
	end
	return candidate
end

-- cut keeps the first characters of a text.
function M.cut(text, count)
	local at, seen = 1, 0
	while at <= #text and seen < count do
		at, seen = at + 1, seen + 1
		while at <= #text and text:byte(at) >= 128 and text:byte(at) < 192 do
			at = at + 1
		end
	end
	return text:sub(1, at - 1)
end

-- find returns the agent of that name or id, or why there is none. the first characters of an id are enough.
function M.find(name)
	name = name:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	local begins, names = {}, {}
	for _, agent in ipairs(M.children) do
		if same(agent.name, name) or agent.id == name then
			return agent
		end
		if #name >= 6 and agent.id:sub(1, #name) == name then
			begins[#begins + 1] = agent
		end
		names[#names + 1] = '"' .. (agent.name ~= "" and agent.name or agent.id) .. '"'
	end
	if #begins == 1 then
		return begins[1]
	end
	if #begins > 1 then
		return nil, "the ids of " .. #begins .. ' agents begin with "' .. name .. '"'
	end
	if #names == 0 then
		return nil, "this conversation has started no agents"
	end
	return nil, 'this conversation has no agent "' .. name .. '"; its agents are ' .. table.concat(names, ", ")
end

-- states says in words what an agent does.
local states = { asking = "asks you", working = "working" }

-- state is what an agent does right now.
function M.state(id)
	local live = M.live[id]
	return live and states[live.state] or "at rest"
end

-- list gives every agent with its state, in the order they were started.
function M.list(shown)
	local found = {}
	for _, agent in ipairs(M.children) do
		found[#found + 1] = {
			id = agent.id,
			name = agent.name ~= "" and agent.name or agent.id:sub(1, 8),
			state = M.state(agent.id),
			phase = M.live[agent.id] and M.live[agent.id].phase or "",
			on_screen = agent.id == shown,
		}
	end
	return found
end

-- hear keeps what the open conversations do. opened is called when the user has another conversation open than before,
-- and changed whenever there is something new to show.
function M.hear(ctx, opened, changed)
	local root, unknown = nil, false
	local known = {}
	for _, agent in ipairs(M.children) do
		known[agent.id] = true
	end
	M.live = {}
	for _, item in ipairs(ctx.data.items or {}) do
		if not item.parent or item.parent == "" then
			root = item.id
		elseif item.state ~= "resting" then
			M.live[item.id], begun[item.id] = item, true
		end
	end
	for _, item in pairs(M.live) do
		unknown = unknown or item.parent == root and not known[item.id]
	end
	if not root then
		return
	end

	local function ready(problem)
		if problem then
			return
		end
		changed()
		if looked ~= root then
			looked = root
			opened(root)
		end
	end
	if M.root ~= root or unknown then
		read(root, ready)
	else
		ready()
	end
end

return M
