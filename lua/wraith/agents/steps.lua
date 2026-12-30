-- steps reads what an agent has done so far, for the assistant that started it.
local crew = require("wraith.agents.crew")

local M = {}

-- the most steps one reply lists.
local most = 60

local roles = { user = "prompt", notice = "note", assistant = "agent" }

-- line writes one step on one line.
local function line(step)
	local text = step.preview:gsub("%s+", " ")
	local short = crew.cut(text, 160)
	if #short < #text or step.content_bytes > #step.preview then
		short = short .. "…"
	end
	return (step.index + 1) .. " " .. (roles[step.role] or step.role) .. ": " .. short
end

-- list names the newest steps, oldest first, as many as the reply holds.
local function list(agent, state, budget, done)
	wraith.sessions.get(
		{ id = agent.id },
		crew.answered(function(saved, problem)
			if problem then
				return done(nil, problem.message)
			end
			wraith.sessions.messages(
				{ id = agent.id, from = math.max(0, saved.message_count - most), limit = most },
				crew.answered(function(page, failed)
					if failed then
						return done(nil, failed.message)
					end
					local head = 'agent "' .. agent.name .. '" is ' .. state .. ", " .. saved.message_count .. " steps"
					local room, lines = budget - #head - 160, {}
					for index = #page.items, 1, -1 do
						local text = line(page.items[index])
						if #text + 1 > room then
							break
						end
						room = room - #text - 1
						table.insert(lines, 1, text)
					end
					local first = saved.message_count - #lines
					if first > 0 then
						head = head .. "; the first " .. first .. " are left out"
					end
					done({
						text = head .. ". step reads one whole:\n" .. table.concat(lines, "\n"),
						summary = "looked at agent " .. agent.name,
					})
				end)
			)
		end)
	)
end

-- whole reads one step from a byte on.
local function whole(agent, step, from, budget, done)
	wraith.sessions.messages(
		{ id = agent.id, from = step - 1, limit = 1 },
		crew.answered(function(page, problem)
			if problem or not page.items[1] then
				return done(nil, problem and problem.message or 'agent "' .. agent.name .. '" has no step ' .. step)
			end
			local limit = math.max(256, math.min(65536, budget - 200))
			wraith.sessions.message(
				{ id = agent.id, revision = page.revision, index = step - 1, from = from, limit = limit },
				crew.answered(function(read, failed)
					if failed then
						return done(nil, failed.message)
					end
					local head = "step " .. step .. ' of agent "' .. agent.name .. '"'
					if from > 0 then
						head = head .. " from byte " .. from
					end
					if not read.complete then
						head = head .. "; more follows: repeat the call with from " .. read.next
					end
					done({
						text = head .. ":\n" .. read.text,
						summary = "read step " .. step .. " of agent " .. agent.name,
					})
				end)
			)
		end)
	)
end

-- read answers one call: a list of the steps, or one of them.
function M.read(agent, state, arguments, budget, done)
	if arguments.step then
		whole(agent, arguments.step, arguments.from or 0, budget, done)
	else
		list(agent, state, budget, done)
	end
end

return M
