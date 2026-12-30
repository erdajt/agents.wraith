# agents

background agents and forks for wraith. the model hands a task to another conversation, which works beside the one on screen and reports back when it is done.

| model tool | what it does |
| --- | --- |
| `agent` | starts an empty conversation that knows only the prompt the caller writes for it |
| `fork` | starts a copy of the calling conversation, as it was when the tool was called |
| `send_message` | sends a further prompt to one of them; with `interrupt` it replaces what a working one is doing |
| `agent_steps` | reads what one has done so far, a line for each step, or one step whole |
| `agent_stop` | stops one with the commands it runs; `send_message` lets it go on |

an agent's name is the description it was started with, numbered when another agent of the conversation already has it. the tools take that name, and receipts and reports say it. the model gets a receipt at once and the report as a notification when the agent ends: its last answer, or that it failed, was stopped or was cut off when wraith closed. each end is told once, and also reaches a conversation that is opened again later. an agent the model stopped itself does not wake it, and what an agent answers you directly is not reported.

starting or steering an agent opens no approval dialog; every command an agent asks for still does, named with the agent. an agent uses the workspace's provider, model, private values and approval rules. it cannot start agents of its own. wraith runs up to 8 at once.

## the page of agents

`/agents` or `alt+a` opens one floating window in the middle of the screen with every agent the conversation started: what waits for you first, then what works, then what rests, each with what it is doing. the page keeps itself current while it is open, and a shell that opens closes it. `/agents NAME` goes to one without the page.

| key | what it does |
| --- | --- |
| `j` `k` | move |
| enter | put the agent under the cursor on screen, where what you send goes to it; on `your conversation`, go back |
| `x` | stop the agent under the cursor |
| `r` | draw the list again |
| `q`, `esc` or `alt+a` | close the page |

`alt+l` and `alt+h` go forward and back through your conversation and its agents without the page, and so do `gt` and `gT` in the conversation. the first time you write to an agent it is told that you are the one writing now.

## the keys and the page

the keys are settings: `packages.agents.key`, `packages.agents.next_key` and `packages.agents.previous_key`, in `config.yaml`, in `/settings.packages` or with `/set`. an empty one leaves its key out. one that is no key, or that is the key of another of them already, is named in a notice, and the usual one holds, or none where that is taken too. a changed key holds at once. a key you mapped to something else stays yours. options hold at every start whatever the file says:

```lua
require("shroud").setup({
	{
		"erdajt/agents.wraith",
		opts = {
			key = "alt+a", -- opens and closes the page; false for no key
			next_key = "alt+l",
			previous_key = "alt+h",
			page = {
				width = 76,
				height = 18,
				keys = { open = "<CR>", stop = "x", refresh = "r", close = "q" },
				hints = true, -- the row that names the keys; false for none, "tips" to follow wraith's tips setting
			},
		},
	},
})
```

## what other packages can read

the package publishes two [status values](https://github.com/erdajt/wraith/blob/main/docs/lua/workspace.md#the-status), `ctx.status.values.agents`:

| key | text | data |
| --- | --- | --- |
| `agents` | `agents 1/3`, with `◆1` when one asks you; none without agents | `{ all, working, asking }` |
| `place` | `agent 1/3` while an agent is on screen, also in wraith's header | none |

## install

wraith ships this package and declares it to [shroud](https://github.com/erdajt/shroud.wraith) by default. to leave it out:

```lua
require("shroud").setup({
	{ "erdajt/agents.wraith", enabled = false },
})
```

with a wraith that does not ship it:

```lua
require("shroud").setup({
	{ "erdajt/agents.wraith", main = "wraith.agents", config = true },
})
```

requires wraith host api 2 with the capabilities `conversations_create`, `conversations_tell`, `requests_before`, `stop_asked` and `package_settings`. an older wraith says that the package needs a newer one. the package has to be loaded under the name `agents`, which Shroud does.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --check --verify lua
```

wraith's integration tests drive the pinned commit of this package through the host: a brief and a fork with their reports, messages, steps and stops, leaving a conversation and coming back, a reload, an agent that was cut off, and the page with its keys. set `WRAITH_AGENTS_SOURCE` to a checkout and run `go test ./internal/ui` in wraith's repository to test that instead of the pinned commit.

licensed under [gnu gpl v3](LICENSE).
