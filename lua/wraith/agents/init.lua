local crew = require("wraith.agents.crew")
local keys = require("wraith.agents.keys")
local report = require("wraith.agents.report")

local M = {}

-- settings are the keys the user may change in config.yaml and /settings, in the order they are given out; empty for
-- none.
local settings = {
	{ "key", "alt+a", "opens and closes the page of agents" },
	{ "next_key", "alt+l", "goes to the next of your conversation and its agents" },
	{ "previous_key", "alt+h", "goes to the one before" },
}

local chat = { "chat.normal", "chat.visual" }
local page_modes = { "prompt.insert", "prompt.normal", "chat.normal", "buffer.normal" }
local everywhere = { "prompt.insert", "prompt.normal", "prompt.visual", "chat.normal", "chat.visual", "buffer.insert" }

local speaks = table.concat({
	"the user has opened this conversation and is reading it. from here on a message may be written by the user",
	"themselves: answer them directly, and still end with a report when you were given a task.",
}, " ")

-- usable writes a key as a mapping names it, false for none, and says what is wrong with one that is no key.
local function usable(name, value)
	if value == "" then
		return false
	end
	local mapping = keys.notation(value)
	if not pcall(wraith.keymap.validate, "buffer.normal", mapping) then
		return nil, ("packages.agents.%s is a key such as alt+a, and not %s"):format(name, value)
	end
	return mapping
end

-- define makes the keys settings, with what setup was given for them.
local function define(options)
	for name in pairs(options) do
		local known = name == "page"
		for _, setting in ipairs(settings) do
			known = known or setting[1] == name
		end
		assert(known, "unknown agents option: " .. tostring(name))
	end
	for _, setting in ipairs(settings) do
		local name, usual, about = setting[1], setting[2], setting[3]
		local value = options[name]
		assert(
			value == nil or value == false or type(value) == "string" and #value > 0 and #value <= 128,
			"agents " .. name .. " is a key or false"
		)
		local given = value
		if value == false then
			given = ""
		end
		wraith.settings.define(name, {
			default = usual,
			given = given,
			description = about,
			-- an older wraith has no sections and lists the settings by package.
			section = wraith.capabilities.settings_sections and "keys" or nil,
		})
	end
end

-- chosen reads the keys the user set. one that is no key or is taken gets its usual one, or none where that is taken too,
-- and is told of.
local function chosen()
	local use, taken, wrongs = {}, {}, {}
	for _, setting in ipairs(settings) do
		local name, usual = setting[1], setting[2]
		local key, wrong = usable(name, wraith.config.get("packages.agents." .. name))
		if key and taken[keys.spoken(key)] then
			wrong = ("packages.agents.%s is %s, the key of %s"):format(name, keys.spoken(key), taken[keys.spoken(key)])
		end
		if wrong then
			key = not taken[usual] and usable(name, usual)
			wrongs[#wrongs + 1] = wrong .. ": agents uses " .. (key and usual or "none")
		end
		if key then
			taken[keys.spoken(key)] = name
		end
		use[name] = key
	end
	return use, table.concat(wrongs, " · ")
end

-- show opens one of the conversations.
local function show(id)
	wraith.commands.run("resume", { argument = id })
end

-- turn returns what a key does that goes through the conversation of the user and its agents, around the end.
local function turn(by)
	return function(ctx)
		local status = ctx.status
		crew.of(status.conversation, function(problem)
			if problem then
				return wraith.notify("agents: " .. problem.message)
			end
			if #crew.children == 0 then
				return wraith.notify("this conversation has started no agents")
			end
			local stops, at = { status.conversation }, 1
			for index, agent in ipairs(crew.children) do
				stops[#stops + 1] = agent.id
				if agent.id == status.session then
					at = index + 1
				end
			end
			show(stops[(at - 1 + by) % #stops + 1])
		end)
	end
end

-- publish says how many agents there are and which one is on screen, for whatever draws the status.
local function publish(status)
	local agents = crew.list(status.session)
	local working, asking, place = 0, 0, nil
	for index, agent in ipairs(agents) do
		working = working + (agent.state == "working" and 1 or 0)
		asking = asking + (agent.state == "asks you" and 1 or 0)
		place = place or agent.on_screen and index
	end
	if #agents == 0 then
		wraith.status.clear("agents")
	else
		local text = "agents " .. working .. "/" .. #agents
		wraith.status.set("agents", {
			text = asking > 0 and text .. " ◆" .. asking or text,
			data = { all = #agents, working = working, asking = asking },
		})
	end
	if place then
		wraith.status.set("place", { text = "agent " .. place .. "/" .. #agents, header = "second" })
	else
		wraith.status.clear("place")
	end
end

-- speaks_up tells an agent once that the user writes to it now.
local function speaks_up(ctx)
	local call = ctx.invocation.id
	if not ctx.data.direct then
		return wraith.invocation.finish(call, {})
	end
	wraith.sessions.get(
		{ id = ctx.data.session },
		crew.answered(function(saved)
			local ours = saved and (not saved.run or saved.run.by == "agents")
			local notice =
				{ text = speaks, shown = "you opened this conversation: from here on the agent answers you directly" }
			notice.key = "speaks"
			wraith.invocation.finish(call, { notices = ours and { notice } or {} })
		end)
	)
end

-- setup gives the assistant its agents, and the user the page of them and the keys that go through them.
function M.setup(options)
	options = options or {}
	local able = wraith.capabilities
	assert(
		able.conversations_create
			and able.conversations_tell
			and able.requests_before
			and able.package_settings
			and able.stop_asked,
		"agents needs a newer wraith"
	)

	define(options)
	local use, wrong = chosen()
	if wrong ~= "" then
		wraith.schedule(function()
			wraith.notify(wrong)
		end)
	end
	require("wraith.agents.tools").setup()
	wraith.requests.before("agents", speaks_up)

	local page = require("wraith.agents.page").new(options.page)
	-- the news is kept and worked on in a callback of its own: what an observer that ran out of time began would be lost.
	local news, rested = nil, {}
	wraith.events.on("conversations_changed", function(ctx)
		news = ctx
		for _, work in ipairs(ctx.data.rested or {}) do
			rested[#rested + 1] = work
		end
		wraith.schedule(function()
			local heard, ends = news, rested
			news, rested = nil, {}
			if heard then
				crew.hear(heard, report.opened, function()
					publish(heard.status)
					page.changed(heard.status)
				end)
			end
			report.rested(ends)
		end)
	end)
	wraith.events.on("session_changed", function()
		wraith.schedule(function(ctx)
			if crew.root == ctx.status.conversation then
				publish(ctx.status)
			end
		end)
	end)

	wraith.commands.create("agents", function(ctx)
		if (ctx.argument or "") == "" then
			return page.toggle(ctx)
		end
		crew.of(ctx.status.conversation, function(problem)
			local agent, unknown = crew.find(ctx.argument)
			if problem or not agent then
				return wraith.notify(problem and problem.message or unknown)
			end
			show(agent.id)
		end)
	end, "open the page of agents, or go to one by its name", { leader = "a", arguments = "optional" })

	local does = {
		key = { modes = page_modes, run = page.toggle, about = "open or close the page of agents" },
		next_key = { modes = everywhere, run = turn(1), about = "go to the next agent" },
		previous_key = { modes = everywhere, run = turn(-1), about = "go to the agent before" },
	}
	-- map gives a key what it does wherever the user has not mapped it to something else.
	local function map(name)
		local act = does[name]
		for _, mode in ipairs(use[name] and act.modes or {}) do
			wraith.keymap.set(mode, use[name], act.run, act.about, { default = true })
		end
	end
	for name in pairs(does) do
		map(name)
	end
	wraith.events.on("config_changed", function(ctx)
		wraith.schedule(function()
			if not table.concat(ctx.data.changed, "\n"):find("packages.agents.", 1, true) then
				return
			end
			local now, taken = chosen()
			local changed = {}
			for name, key in pairs(now) do
				if key ~= use[name] then
					changed[#changed + 1] = name
					for _, mode in ipairs(use[name] and does[name].modes or {}) do
						wraith.keymap.release(mode, use[name])
					end
					use[name] = key
				end
			end
			for _, name in ipairs(changed) do
				map(name)
			end
			if taken ~= "" then
				wraith.notify(taken)
			end
		end)
	end)
	for key, by in pairs({ gt = 1, gT = -1 }) do
		local go = turn(by)
		for _, mode in ipairs(chat) do
			wraith.keymap.set(mode, key, function(ctx)
				if ctx.input.mode:find("^chat%.") then
					go(ctx)
				end
			end, by == 1 and "go to the next agent" or "go to the agent before", { default = true })
		end
	end
end

return M
