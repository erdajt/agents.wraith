-- report tells the user's conversation once what became of the work an agent was given.
local crew = require("wraith.agents.crew")

local M = {}

-- the agents looked at when a conversation is opened, the newest first.
local newest = 32

-- told holds the runs that were reported, and stops who asked an agent to stop.
local told, stops = {}, {}

local ends = {
	replied = "replied",
	ended = "ended without an answer",
	failed = "failed",
	stopped = "was stopped",
}

-- stopping remembers who stops an agent: "user" or "assistant".
function M.stopping(id, who)
	stops[id] = who
end

-- tell gives the conversation a message under a key that keeps it from standing there twice.
local function tell(root, message)
	local function try()
		wraith.conversations.tell(
			message,
			crew.answered(function(_, problem)
				if not problem then
					told[message.key] = true
				elseif problem.code == "limit" then
					wraith.timer.start(5000, function(ctx)
						if ctx.resource.final then
							wraith.resource.release(ctx.resource.id)
						end
						try()
					end)
				elseif problem.code ~= "resting" then
					wraith.notify("agents: " .. problem.message)
				end
			end)
		)
	end
	message.session = root
	try()
end

-- answer reads the last message of an agent, if that is the assistant's.
local function answer(id, count, done, tries)
	wraith.sessions.messages(
		{ id = id, from = count - 1, limit = 1 },
		crew.answered(function(page, problem)
			local last = page and page.items[1]
			if not last or last.role ~= "assistant" then
				return done(nil, problem)
			end
			wraith.sessions.message(
				{ id = id, revision = page.revision, index = last.index, limit = 65536 },
				crew.answered(function(read, failed)
					if failed and failed.code == "stale_revision" and (tries or 0) < 5 then
						return answer(id, count, done, (tries or 0) + 1)
					end
					done(read and read.text, failed)
				end)
			)
		end)
	)
end

-- lasted is how long an agent was at work, for the user.
local function lasted(ms)
	local seconds = math.floor((ms or 0) / 1000 + 0.5)
	if seconds < 60 then
		return seconds > 0 and " · " .. seconds .. "s" or ""
	end
	return (" · %dm%02ds"):format(math.floor(seconds / 60), seconds % 60)
end

-- settle reports one end: what the agent said, or why it said nothing. only a stop the assistant asked for itself does
-- not wake it.
local function settle(root, name, work, by)
	local why, stopped = work.error or "", work.reason == "stopped"
	local head = 'agent "' .. name .. '" ' .. (ends[work.reason] or work.reason)
	if stopped and by then
		head = head .. (by == "user" and " by the user" or " as you asked")
	elseif stopped and why:find("^stopped ") then
		head = 'agent "' .. name .. '" was ' .. why
	elseif work.reason ~= "replied" and why ~= "" then
		head = head .. ": " .. why
	end

	local function send(text)
		local message = {
			key = work.run,
			wake = not stopped or by ~= "assistant",
			text = head,
			shown = head .. lasted(work.elapsed_ms),
		}
		if text and text ~= "" then
			if #text > 2048 then
				message.text = head .. "; agent_steps reads all of it where it is cut here"
			end
			message.text, message.detail = message.text .. "\n\n" .. text, text
		end
		tell(root, message)
	end
	if work.answered then
		answer(work.id, work.messages, function(text, problem)
			send(text or problem and "[its answer could not be read: " .. problem.message .. "]")
		end)
	else
		send()
	end
end

-- rested reports the agents that came to rest. what the user set to work themselves was read there.
function M.rested(items)
	for _, work in ipairs(items or {}) do
		local by = stops[work.id]
		stops[work.id] = nil
		if work.run and not told[work.run] then
			wraith.sessions.get(
				{ id = work.id },
				crew.answered(function(saved)
					if saved and saved.run and saved.run.by == "agents" then
						settle(work.parent, saved.label, work, by)
					end
				end)
			)
		end
	end
end

-- opened reports what ended while its conversation was not open, and what was cut off when wraith closed. one agent is
-- read after the other.
function M.opened(root)
	local waiting = {}
	for index = #crew.children, math.max(1, #crew.children - newest + 1), -1 do
		waiting[#waiting + 1] = crew.children[index].id
	end

	local at = 0
	local function step()
		at = at + 1
		local id = waiting[at]
		if not id or crew.root ~= root then
			return
		end
		if crew.live[id] then
			return step()
		end
		wraith.sessions.get(
			{ id = id },
			crew.answered(function(saved)
				local run = saved and saved.run
				if run and run.by == "agents" and not told[run.id] then
					if run.reason and run.reason ~= "" then
						settle(root, saved.label, {
							id = id,
							run = run.id,
							reason = run.reason,
							error = run.error,
							answered = run.reason == "replied",
							messages = saved.message_count,
						})
					elseif crew.lost(id) then
						local head = 'agent "' .. saved.label .. '" was cut off when wraith closed'
						tell(root, {
							key = run.id .. ":cut",
							text = head .. "; send_message lets it go on",
							shown = head,
						})
					end
				end
				step()
			end)
		)
	end
	step()
end

return M
