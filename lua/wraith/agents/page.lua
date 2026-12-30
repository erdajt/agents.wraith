local crew = require("wraith.agents.crew")
local spoken = require("wraith.agents.keys").spoken
local report = require("wraith.agents.report")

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

	local buffer, window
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

	-- draw writes the agents as they are now.
	local function draw(status)
		if not buffer or not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
			return
		end

		local agents, working, asking = {}, 0, 0
		for index, agent in ipairs(crew.list(status.session)) do
			agents[#agents + 1] = { agent = agent, index = index }
			working = working + (agent.state == "working" and 1 or 0)
			asking = asking + (agent.state == "asks you" and 1 or 0)
		end
		table.sort(agents, function(left, right)
			local a, b = rank[left.agent.state] or 3, rank[right.agent.state] or 3
			if a ~= b then
				return a < b
			end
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
			if agent.state == "working" and agent.phase ~= "" then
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

		local away = status.session ~= status.conversation
		lines[#lines + 1] = "⌂ your conversation" .. (away and "" or " · on screen")
		at[#lines] = { home = status.conversation, away = away }
		paint(#lines - 1, 0, 1, { foreground = "second" })

		lines[#lines + 1] = ""
		local count = #agents == 1 and "1 agent" or #agents .. " agents"
		local summary = count
		if working > 0 then
			summary = summary .. " · " .. working .. " working"
		end
		if asking > 0 then
			summary = summary .. " · " .. asking .. " waiting for you"
		end
		lines[#lines + 1] = summary
		paint(#lines - 1, 0, runes(summary), { foreground = "muted" })

		if hints == true or hints == "tips" and status.tips ~= false then
			local row, column = "", 0
			for _, action in ipairs({ "open", "stop", "refresh", "close" }) do
				local key = keys[action] and spoken(keys[action])
				if key then
					local label = key .. " " .. action .. "  "
					paint(
						#lines,
						column,
						column + runes(key),
						{ foreground = action == "close" and "hint_quit" or "accent" }
					)
					row, column = row .. label, column + runes(label)
				end
			end
			lines[#lines + 1] = (row:gsub("%s+$", ""))
		end

		wraith.buffers.set_lines(buffer, 0, -1, lines)
		wraith.buffers.set_spans(buffer, spans)
	end

	function api.close()
		if shown() then
			wraith.windows.close(window)
		end
		window = nil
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
					report.stopping(row.id, "user")
					wraith.conversations.stop(
						{ session = row.id, asked = true },
						crew.answered(function(stopped, problem)
							if problem or stopped.status == "resting" then
								report.stopping(row.id, nil)
							end
							wraith.notify(
								problem and problem.message
									or stopped.status == "resting" and row.name .. " is at rest"
									or "stopping " .. row.name
							)
						end)
					)
				end
			end,
			refresh = function(ctx)
				draw(ctx.status)
			end,
			close = function()
				api.close()
			end,
		}
		local about = {
			open = "open the conversation of an agent",
			stop = "stop an agent",
			refresh = "draw the agents again",
			close = "close the page",
		}
		wraith.buffers.set_keymap(buffer, "buffer.normal", "<Esc>", actions.close, about.close)
		for action, key in pairs(keys) do
			if key then
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, actions[action], about[action])
			end
		end
	end

	-- changed draws the page anew while it is open.
	function api.changed(status)
		if window then
			draw(status)
		end
	end

	-- open shows the page in the middle of the screen.
	local function open(ctx)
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
		window = wraith.windows.open(buffer, {
			kind = "float",
			position = "center",
			width = width,
			height = height,
			focus = true,
			title = "agents",
		})
	end

	-- toggle opens the page, or closes it when it is the one open.
	function api.toggle(ctx)
		if shown() then
			api.close()
		else
			crew.of(ctx.status.conversation, function(problem)
				if problem then
					wraith.notify("agents: " .. problem.message)
				else
					open(ctx)
				end
			end)
		end
	end

	return api
end

return M
