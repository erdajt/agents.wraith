local crew = require("wraith.agents.crew")
local report = require("wraith.agents.report")
local steps = require("wraith.agents.steps")

local M = {}

local reporting = table.concat({
	"you get a receipt now and its report as a notification when it ends; do not wait for it or predict its result.",
	"the user does not see the report, so relay what matters.",
	"its name is the description you give it, and the receipt and the report say it.",
	"send_message to that name continues or redirects it, agent_stop ends it,",
	"and agent_steps reads what it has done so far when a decision depends on that.",
}, " ")

local agent_description = table.concat({
	"start an agent: another conversation that works on a task in the background while you carry on.",
	"it starts empty and knows only what you put in the prompt, so you choose its context:",
	"state the goal, what you already ruled out, where to look and what to report back.",
	reporting,
	"use it for independent work you can run in parallel or that would fill this conversation with detail you do not need.",
	"do the work yourself when it is a few steps or a lookup whose target you already know.",
}, " ")

local fork_description = table.concat({
	"fork this conversation: a copy of it, with everything said so far, works on a task in the background while you carry on.",
	"the prompt can be a short directive because the fork already knows what you know.",
	reporting,
	"use it when the task needs the context of this conversation; use agent when a written brief is enough.",
}, " ")

local message_description = table.concat({
	"send a further prompt to an agent or fork you started, with its conversation intact.",
	"a resting one resumes and reports again as a notification; a working one takes the message with its next step.",
	"set interrupt to end what a working one is doing and give it this message instead.",
}, " ")

local agent_notice = table.concat({
	"you are an agent started by another conversation to do the task below. the user is not reading this conversation.",
	"the task and any later message here were written by that conversation's assistant, not by the user.",
	"do the work directly; you cannot start agents or forks. requests for approval reach the user and name you.",
	"end with a report for the conversation that started you: what you found or did, with the evidence it needs.",
}, " ")

local fork_notice = table.concat({
	"you are now a fork of the conversation above, working in the background on the task below.",
	"the original conversation continues without you and the user is not reading this one.",
	"the task and any later message here were written by the original conversation's assistant, not by the user.",
	"commands the original started are not yours to wait for.",
	"do the work directly; you cannot start agents or forks. requests for approval reach the user and name you.",
	"end with a report for the conversation that forked you: what you found or did, with the evidence it needs.",
}, " ")

-- what a message to an agent met, for the assistant that sent it.
local met = {
	started = "%s goes on with this message and reports when it is done",
	queued = "queued for %s, which is still working; it reports when it is done",
	interrupted = "%s was interrupted and given this message instead; it reports when it is done",
	withdrawn = "%s was waiting for the user to answer a request, which is now withdrawn and did not run; it was given "
		.. "this message instead and reports when it is done",
	deciding = "%s has a request before the user, who is deciding on it now; nothing takes that from them. this message "
		.. "is first in line, and it reports when it is done",
}

local to = {
	type = "string",
	minLength = 1,
	maxLength = 64,
	description = "its name, as the receipt and the report give it",
}

-- label makes a description one printable line of at most 40 characters.
local function label(value)
	local text = tostring(value or ""):gsub("%c", " "):gsub("%s+", " "):gsub("^ ", "")
	text = crew.cut(text, 40):gsub(" $", "")
	return text ~= "" and text or "agent"
end

local function quoted(name)
	return 'agent "' .. name .. '"'
end

-- register offers a tool to the user's own conversation. starting or steering an agent is no decision to approve:
-- every command it asks for still is. the handler gets the call and a function that ends it.
local function register(name, description, parameters, run)
	parameters.type, parameters.additionalProperties = "object", false
	wraith.tools.register(name, {
		description = description,
		inline = true,
		references = true,
		approval = "none",
		scope = "own",
		parameters = parameters,
		run = function(ctx)
			local call = ctx.invocation.id
			local function done(answer, problem)
				if answer then
					wraith.invocation.finish(call, answer)
				else
					wraith.invocation.fail(call, problem)
				end
			end
			crew.of(ctx.data.session, function(problem)
				if problem then
					return done(nil, problem.message)
				end
				run(ctx.data.arguments, done, ctx)
			end)
		end,
	})
end

-- start returns a handler that starts a conversation for the call, empty or as a copy of the caller.
local function start(notice, shown, copy)
	return function(arguments, done)
		local name = crew.free(label(arguments.description))
		wraith.conversations.create(
			{ label = name, text = arguments.prompt, notice = { text = notice, shown = shown }, copy = copy },
			crew.answered(function(started, problem)
				if problem then
					return done(nil, problem.message)
				end
				crew.add(started.id, name)
				done({ text = quoted(name) .. " started", summary = "started " .. quoted(name) })
			end)
		)
	end
end

-- task is the argument schema agent and fork share.
local function task(prompt)
	return {
		properties = {
			description = {
				type = "string",
				maxLength = 40,
				description = "three to five words naming the task; it becomes the name you and the user call it by",
			},
			prompt = { type = "string", minLength = 1, description = prompt },
		},
		required = { "description", "prompt" },
	}
end

-- named finds the agent a call names, or ends the call with why there is none.
local function named(run)
	return function(arguments, done, ctx)
		local agent, problem = crew.find(arguments.to)
		if not agent then
			return done(nil, problem)
		end
		run(agent, arguments, done, ctx)
	end
end

-- setup registers what the assistant starts, steers, reads and stops agents with.
function M.setup()
	register(
		"agent",
		agent_description,
		task("the task, complete enough to act on alone"),
		start(agent_notice, "an agent, started by the assistant of another conversation", false)
	)
	register(
		"fork",
		fork_description,
		task("what the fork should do"),
		start(fork_notice, "a fork, working on this task while the conversation goes on without it", true)
	)
	register(
		"send_message",
		message_description,
		{
			properties = {
				to = to,
				message = { type = "string", minLength = 1 },
				interrupt = {
					type = "boolean",
					description = "end what a working one is doing and give it this message at once",
				},
			},
			required = { "to", "message" },
		},
		named(function(agent, arguments, done)
			wraith.conversations.send(
				{ session = agent.id, text = arguments.message, interrupt = arguments.interrupt == true },
				crew.answered(function(sent, problem)
					if problem then
						return done(nil, problem.message)
					end
					crew.woke(agent.id)
					done({
						text = (met[sent.status] or met.queued):format(quoted(agent.name)),
						summary = "wrote to " .. quoted(agent.name),
					})
				end)
			)
		end)
	)
	register(
		"agent_steps",
		"read what an agent or fork you started has done so far: one line for each step, newest last, or one step whole. "
			.. "its report arrives by itself, so never read in a loop to wait. where its conversation was compacted, only "
			.. "what is left of it can be read.",
		{
			properties = {
				to = to,
				step = { type = "integer", minimum = 1, description = "the number of a step to read whole" },
				from = { type = "integer", minimum = 0, description = "the byte of that step to go on from" },
			},
			required = { "to" },
		},
		named(function(agent, arguments, done, ctx)
			steps.read(agent, crew.state(agent.id), arguments, ctx.data.budget, done)
		end)
	)
	register(
		"agent_stop",
		"stop an agent or fork you started, with the commands it runs. what it has done stays in its conversation, and "
			.. "send_message lets it go on.",
		{ properties = { to = to }, required = { "to" } },
		named(function(agent, _, done)
			report.stopping(agent.id, "assistant")
			wraith.conversations.stop(
				{ session = agent.id },
				crew.answered(function(stopped, problem)
					if problem or stopped.status == "resting" then
						report.stopping(agent.id, nil)
					end
					if problem then
						return done(nil, problem.message)
					end
					local text = stopped.status == "resting" and " was at rest, so nothing was stopped"
						or " is stopping"
					done({ text = quoted(agent.name) .. text, summary = quoted(agent.name) .. text })
				end)
			)
		end)
	)
end

return M
