# agents

background agents and forks for wraith. the model hands a task to another conversation, which works beside the one on screen and reports back when it is done.

| model tool | what it does |
| --- | --- |
| `agent` | starts an empty conversation that knows only the prompt the caller writes for it |
| `fork` | starts a copy of the calling conversation, as it was when the tool was called |
| `send_message` | sends a further prompt to one of them, by the conversation id in its report |

`/agents` lists the conversations the current one started; Enter opens the selected one.

each call is a background job. the model gets a receipt at once and the report with the job's completion notice. stop one from `/jobs` or with the model's `task_stop`. an agent or fork uses the workspace's provider, model, private values and approval rules; its approval requests open over the current view, named with the task. neither can start agents or forks of its own.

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

requires wraith host api 2 and `wraith.capabilities.conversations`.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --check --verify lua
```

wraith's integration tests drive the pinned commit of this package through the host: a fork, its report, a follow-up message and the listing.

licensed under [gnu gpl v3](LICENSE).
