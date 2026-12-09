local M = {}

local reporting = table.concat({
	"you get a receipt now and its report as a notification when it ends; do not wait for it or predict its result.",
	"the user does not see the report, so relay what matters.",
	"its name is the description you give it, and the receipt and the report say it.",
	"send_message to that name continues or redirects it;",
	"task_stop with the job id from the receipt ends it,",
	"and task_output or task_search with that id read the steps it has taken so far when a decision depends on them.",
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

-- label makes a description fit the one printable line the host shows on approvals.
local function label(value)
	local text = tostring(value or ""):gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")

	return text ~= "" and text or nil
end

-- list offers the conversations this one started and opens the chosen one.
local function list(ctx)
	local found = {}

	local function offer()
		if #found == 0 then
			wraith.notify("this conversation has started no agents")
			return
		end

		-- the one that changed last comes first.
		table.sort(found, function(a, b)
			return a.updated > b.updated
		end)

		local items = {}
		for _, agent in ipairs(found) do
			local name = agent.label ~= "" and agent.label or agent.title
			items[#items + 1] = {
				id = agent.id,
				label = name,
				detail = agent.message_count .. " messages · " .. agent.updated .. " · " .. agent.id,
			}
		end

		wraith.ui.select(items, { title = "agents · enter opens the conversation" }, function(choice)
			if not choice.data.cancelled then
				wraith.commands.run("resume", { argument = choice.data.item_id })
			end
		end)
	end

	-- a page looks at only a few saved conversations, so an empty one says nothing until the scan is complete.
	local function read(cursor)
		wraith.sessions.list({ session = ctx.session.id, limit = 100, cursor = cursor }, function(result)
			if not result.data.ok then
				wraith.notify("agents: " .. result.data.error.message)
				return
			end

			local page = result.data.result.page
			for _, agent in ipairs(page.items) do
				found[#found + 1] = agent
			end

			if page.complete or page.next == "" then
				offer()
			else
				read(page.next)
			end
		end)
	end

	read(nil)
end

-- start returns a tool callback that runs a conversation for the call, empty or as a copy of the caller.
local function start(notice, fork)
	return function(ctx)
		local arguments = ctx.data.arguments
		wraith.conversations.run(ctx.invocation.id, {
			prompt = tostring(arguments.prompt),
			label = label(arguments.description),
			notice = notice,
			fork = fork,
		})
	end
end

-- task is the argument schema agent and fork share.
local function task(prompt)
	return {
		type = "object",
		properties = {
			description = {
				type = "string",
				maxLength = 40,
				description = "three to five words naming the task; it becomes the name you and the user call it by",
			},
			prompt = { type = "string", description = prompt },
		},
		required = { "description", "prompt" },
		additionalProperties = false,
	}
end

-- setup registers the three model tools, the page of agents and the key that opens it.
-- options: key = "<A-a>" opens and closes the page from the prompt and the conversation (false for none),
-- and page = { width, height, keys = { open, stop, refresh, close } } shapes the page itself.
function M.setup(options)
	assert(wraith.capabilities.conversations, "agents needs a wraith that can run conversations beside the screen")
	options = options or {}
	for name in pairs(options) do
		assert(name == "key" or name == "page", "unknown agents option: " .. tostring(name))
	end
	local key = options.key == nil and "<A-a>" or options.key
	assert(key == false or type(key) == "string" and #key > 0 and #key <= 128, "agents key is a key sequence or false")

	-- starting or steering an agent is not a decision to approve: every command it asks for still is.
	local unasked = wraith.capabilities.tool_approval_none and "none" or nil

	wraith.tools.register("agent", {
		description = agent_description,
		background = true,
		approval = unasked,
		parameters = task("the task, complete enough to act on alone"),
		run = start(agent_notice, false),
	})

	wraith.tools.register("fork", {
		description = fork_description,
		background = true,
		approval = unasked,
		parameters = task("what the fork should do"),
		run = start(fork_notice, true),
	})

	wraith.tools.register("send_message", {
		description = message_description,
		background = true,
		approval = unasked,
		parameters = {
			type = "object",
			properties = {
				to = {
					type = "string",
					minLength = 1,
					maxLength = 64,
					description = "its name, as the receipt and the report give it",
				},
				message = { type = "string" },
				interrupt = {
					type = "boolean",
					description = "end what a working one is doing and give it this message at once",
				},
			},
			required = { "to", "message" },
			additionalProperties = false,
		},
		run = function(ctx)
			local arguments = ctx.data.arguments
			wraith.conversations.run(ctx.invocation.id, {
				prompt = tostring(arguments.message),
				resume = tostring(arguments.to),
				interrupt = arguments.interrupt == true or nil,
			})
		end,
	})

	-- an older wraith does not report what its agents are doing, so it keeps the plain list.
	if not (wraith.capabilities.status and wraith.capabilities.conversation_stop and wraith.capabilities.windows) then
		wraith.commands.create("agents", list, "list the agents and forks this conversation started")
		return
	end

	local page = require("wraith.agents.page").new(options.page)
	wraith.commands.create("agents", page.toggle, "open the page of agents: see them, go into one, stop one")
	if key then
		for _, mode in ipairs({ "prompt.insert", "prompt.normal", "chat.normal", "buffer.normal" }) do
			wraith.keymap.set(mode, key, page.toggle, "open or close the page of agents")
		end
	end
end

return M
