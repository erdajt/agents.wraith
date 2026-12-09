local M = {}

local marks = {
	["asks you"] = { "◆", "warn" },
	["working"] = { "●", "accent" },
	["at rest"] = { "○", "muted" },
}

-- an agent that waits for the user comes first, then the ones at work, then the ones at rest.
local rank = { ["asks you"] = 1, ["working"] = 2, ["at rest"] = 3 }

-- runes counts the characters of a text: rows and spans are placed by character, not by byte.
local function runes(text)
	local _, count = text:gsub("[^\128-\191]", "")
	return count
end

-- new builds the page of agents: one floating window that lists them, opens one and stops one.
function M.new(options)
	options = options or {}
	for key in pairs(options) do
		assert(
			key == "keys" or key == "width" or key == "height" or key == "hints",
			"unknown agents page option: " .. tostring(key)
		)
	end
	local hints = options.hints == nil or options.hints
	assert(hints == true or hints == false or hints == "tips", 'agents page hints is true, false or "tips"')

	local keys = { open = "<CR>", stop = "x", refresh = "r", close = "q" }
	assert(options.keys == nil or type(options.keys) == "table", "agents page keys must be a table")
	for action, key in pairs(options.keys or {}) do
		assert(keys[action] ~= nil, "unknown agents page binding: " .. tostring(action))
		assert(
			key == false or type(key) == "string" and #key > 0 and #key <= 128,
			"invalid agents page binding: " .. action
		)
		keys[action] = key
	end
	for _, key in pairs(keys) do
		if key then
			wraith.keymap.validate("buffer.normal", key)
		end
	end

	local width, height = options.width or 76, options.height or 18
	assert(type(width) == "number" and width >= 40 and width <= 200, "agents page width is 40 to 200")
	assert(type(height) == "number" and height >= 8 and height <= 60, "agents page height is 8 to 60")

	local buffer, window, timer
	local at, api = {}, {}

	-- selected returns what the row under the cursor stands for.
	local function selected(ctx)
		if not buffer or not ctx.input then
			return
		end
		local offset, row = ctx.input.cursor, 1
		for _, line in ipairs(wraith.buffers.get(buffer).lines) do
			local count = runes(line)
			if offset <= count then
				break
			end
			offset, row = offset - count - 1, row + 1
		end
		return at[row]
	end

	local function shown()
		return window ~= nil and pcall(wraith.windows.get, window)
	end

	-- draw writes the agents as the host reports them now.
	local function draw(status)
		if not buffer or not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
			return
		end

		local agents = {}
		for index, agent in ipairs(status.agents or {}) do
			agents[#agents + 1] = { agent = agent, index = index }
		end
		table.sort(agents, function(left, right)
			local a, b = rank[left.agent.state] or 3, rank[right.agent.state] or 3
			if a ~= b then
				return a < b
			end
			-- the one started last is the one most likely looked for.
			return left.index > right.index
		end)

		local widest = 0
		for _, entry in ipairs(agents) do
			widest = math.max(widest, runes(entry.agent.name))
		end

		local lines, spans = {}, {}
		at = {}
		local function paint(line, from, to, style)
			spans[#spans + 1] = {
				start = { line = line, column = from },
				["end"] = { line = line, column = to },
				style = style,
			}
		end

		for _, entry in ipairs(agents) do
			local agent = entry.agent
			local mark = marks[agent.state] or marks["at rest"]
			local said = agent.state
			if agent.state == "working" and type(agent.phase) == "string" and agent.phase ~= "" then
				said = said .. " · " .. agent.phase
			end
			if agent.on_screen then
				said = said .. " · on screen"
			end
			local name = agent.name .. string.rep(" ", widest - runes(agent.name) + 2)
			lines[#lines + 1] = mark[1] .. " " .. name .. said
			at[#lines] = { id = agent.id, name = agent.name, state = agent.state }
			paint(#lines - 1, 0, 1, { foreground = mark[2] })
			paint(#lines - 1, 2, 2 + runes(agent.name), { bold = true })
			paint(#lines - 1, 2 + runes(name), 2 + runes(name) + runes(said), { foreground = "muted" })
		end
		if #agents == 0 then
			lines[#lines + 1] = "no agents yet · the assistant starts one when a task is worth handing over"
			paint(0, 0, runes(lines[1]), { foreground = "muted" })
		end

		lines[#lines + 1] = "⌂ your conversation" .. ((status.agent or "") == "" and " · on screen" or "")
		at[#lines] = { home = status.conversation, away = (status.agent or "") ~= "" }
		paint(#lines - 1, 0, 1, { foreground = "second" })

		lines[#lines + 1] = ""
		local count = #agents == 1 and "1 agent" or #agents .. " agents"
		local summary = count
		if (status.agents_working or 0) > 0 then
			summary = summary .. " · " .. status.agents_working .. " working"
		end
		if (status.agents_asking or 0) > 0 then
			summary = summary .. " · " .. status.agents_asking .. " waiting for you"
		end
		lines[#lines + 1] = summary
		paint(#lines - 1, 0, runes(summary), { foreground = "muted" })

		if hints == true or hints == "tips" and status.tips ~= false then
			local hints, column = "", 0
			for _, action in ipairs({ "open", "stop", "refresh", "close" }) do
				local key = keys[action]
				if key then
					local label = key .. " " .. action .. "  "
					paint(
						#lines,
						column,
						column + runes(key),
						{ foreground = action == "close" and "hint_quit" or "accent" }
					)
					hints, column = hints .. label, column + runes(label)
				end
			end
			lines[#lines + 1] = (hints:gsub("%s+$", ""))
		end

		wraith.buffers.set_lines(buffer, 0, -1, lines)
		wraith.buffers.set_spans(buffer, spans)
	end

	local function rest()
		if timer then
			pcall(wraith.resource.cancel, timer)
			pcall(wraith.resource.release, timer)
			timer = nil
		end
	end

	function api.close()
		if shown() then
			wraith.windows.close(window)
		end
		window = nil
		rest()
	end

	local function bind()
		local actions = {
			open = function(ctx)
				local row = selected(ctx)
				if not row then
					return
				end
				if row.id then
					api.close()
					wraith.commands.run("resume", { argument = row.id })
				elseif row.away then
					api.close()
					wraith.commands.run("resume", { argument = row.home })
				else
					api.close()
				end
			end,
			stop = function(ctx)
				local row = selected(ctx)
				if not row or not row.id then
					wraith.notify("put the cursor on an agent")
				elseif row.state == "at rest" then
					wraith.notify(row.name .. " is at rest")
				else
					wraith.conversations.stop(row.id)
				end
			end,
			refresh = function(ctx)
				draw(ctx.status)
			end,
			close = function()
				api.close()
			end,
		}
		for action, key in pairs(keys) do
			if key then
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, actions[action], action .. " an agent")
			end
		end
	end

	-- open shows the page in the middle of the screen and keeps it current while it is there.
	function api.open(ctx)
		if buffer and not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
		end
		if not buffer then
			buffer = wraith.buffers.create({ name = "agents", lines = { "agents" } })
			bind()
		end
		draw(ctx.status)
		if shown() then
			wraith.windows.focus(window)
			return
		end
		local place = { position = "right", focus = true, title = "agents" }
		if wraith.capabilities.window_center then
			place.kind, place.position, place.width, place.height = "float", "center", width, height
		end
		window = wraith.windows.open(buffer, place)
		if not timer then
			timer = wraith.timer.start(1000, function(tick)
				-- a page closed by the user or by a shell that opened over it stops counting.
				if not shown() then
					window = nil
					rest()
					return
				end
				if tick.status then
					draw(tick.status)
				end
			end, { repeat_ms = 1000 })
		end
	end

	-- toggle opens the page, or closes it when it is the one open.
	function api.toggle(ctx)
		if shown() then
			api.close()
		else
			api.open(ctx)
		end
	end

	return api
end

return M
