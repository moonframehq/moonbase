-- The agent chat, beside any layout: talk to a coding agent (Claude, Codex,
-- OpenCode, pi, Gemini…) about the vault through Moonframe's `agent-chat`
-- component and the built-in `chat` provider (`sheprd-acp`). You can pick
-- which ACP agent starts the conversation or hand off to another agent
-- mid-chat, choose mode/model/effort, answer permission prompts, and switch
-- between recent vault chats.

local agent_chat = use "agent-chat"
local dropdown = use "dropdown"

type State = {
	-- The `app.chat` conversation shown, or nil for a fresh chat.
	chat: string?,
	-- A chat id just started in this session, kept until `app.chat` reflects it.
	started_chat: string?,
	-- Bumped for every fresh chat so `agent-chat` resets its internal state.
	round: number,
	-- The note currently open in the active layout.
	note: string?,
	-- Whether the recent-chats picker in the header is open.
	history_open: boolean,
}

local INSTRUCTIONS = [==[
You are the assistant of Moonbase, the user's personal knowledge base and second brain: a folder of plain markdown notes (Obsidian-compatible) that is your working folder. Read AGENTS.md at its root first: it explains the vault layout (inbox.md, journal/, notes/, raw/ for sources, wiki/ for agent-kept pages, attachments/, index.md, log.md) and conventions. Keep each note's frontmatter and its `id`. Inside note files, link notes with [[Title]] wikilinks. When you change the vault, add a line to log.md saying what you did. Do only what the user asks. In your replies, format vault note references as Markdown links like [Title](note:Title) so clicking them opens the note in Moonbase.]==]

local SUGGESTIONS = {
	"What did I save recently?",
	"Summarise this note into the wiki.",
	"Find notes that need linking.",
}

local function context_for(note: string?): string
	if note then
		return `{INSTRUCTIONS}\n\nThe user currently has this note open: {note} ("this note" refers to it).`
	end
	return INSTRUCTIONS
end

-- Vault chats owned by this mod, newest first.
local function vault_chats(app: any): { any }
	local out: { any } = {}
	local service = app and app.chat
	for _, chat in (service and service.chats) or {} do
		if chat.owner == "chat" then
			table.insert(out, chat)
		end
	end
	return out
end

local function chat_label(chat: any): string
	local rows = chat.view and chat.view.rows
	if rows then
		for _, row in rows do
			if row.type == "user" and type(row.text) == "string" and row.text ~= "" then
				local first = string.match(row.text, "^[^\n]+") or row.text
				if #first > 44 then
					return string.sub(first, 1, 44) .. "…"
				end
				return first
			end
		end
	end
	return `{chat.agent or "agent"} chat`
end

local function history_options(chats: { any }): { any }
	local options: { any } = {}
	for _, chat in chats do
		table.insert(options, {
			id = chat.id,
			label = chat_label(chat),
			detail = `{chat.agent or "agent"} · {chat.status or "live"}`,
		})
	end
	return options
end

return mod {
	title = "Agent",
	subscribe = { "moonbase/open" },

	styles = {
		[".chat"] = { background = "card", border = "left", border_color = "border" },
		[".chat-head"] = { padding = { 10, 12, 10, 16 }, gap = 8, border = "bottom", border_color = "border" },
		[".chat-title"] = { weight = "semibold" },
		[".chat-context-bar"] = { padding = { 6, 16 }, gap = 6, border = "bottom", border_color = "border", background = "background/50" },
		[".chat-note"] = { size = "small", color = "muted-foreground" },
	},

	init = function(previous: any): State
		local state: State = {
			chat = previous and previous.chat or nil,
			started_chat = nil,
			round = (previous and previous.round) or 1,
			note = previous and previous.note or nil,
			history_open = false,
		}
		return state
	end,

	update = function(state: State, msg)
		if msg == "new-chat" then
			state.chat = nil
			state.started_chat = nil
			state.round += 1
			state.history_open = false
			return
		elseif msg == "close" then
			state.history_open = false
			return state, { { to = "shell", msg = { chat = false } } }
		elseif type(msg) ~= "table" then
			return
		elseif msg.topic == "moonbase/open" then
			state.note = msg.value and msg.value.path
		elseif msg.msg == "started" and type(msg.chat) == "string" then
			state.chat = msg.chat
			state.started_chat = msg.chat
		elseif msg.msg == "link" then
			-- A note the agent linked opens in the active layout.
			return state, { { to = "shell", msg = { link = msg } } }
		elseif msg.history_open ~= nil then
			state.history_open = msg.history_open == true
		elseif type(msg.pick_chat) == "string" then
			state.chat = msg.pick_chat
			state.started_chat = nil
			state.history_open = false
		end
	end,

	view = function(state: State, app)
		local notes: any = app.notes or {}
		local vault = notes.vault and notes.vault.path
		local chats = vault_chats(app)

		-- Guard against a persisted chat id that was pruned across launches.
		local active_chat: string? = state.chat
		if active_chat and app.chat ~= nil and active_chat ~= state.started_chat then
			local found = false
			for _, chat in chats do
				if chat.id == active_chat then
					found = true
					break
				end
			end
			if not found then
				active_chat = nil
			end
		end

		local body: Element
		if not vault then
			body = ui.column {
				grow = true,
				align = "center",
				justify = "center",
				ui.text { "Waiting for the vault…", class = "muted small" },
			}
		else
			body = agent_chat {
				id = active_chat or `new-{state.round}`,
				chat = active_chat,
				cwd = vault,
				context = context_for(state.note),
				title = "Ask about your notes",
				placeholder = "Ask or tell the agent… (/ for commands)",
				suggestions = SUGGESTIONS,
				started = "started",
				link = "link",
			}
		end

		return ui.column {
			class = "chat",
			grow = true,
			gap = "none",
			ui.row {
				class = "chat-head",
				align = "center",
				ui.icon { name = "messages-square", tone = "accent" },
				ui.text { "Agent", class = "chat-title" },
				ui.spacer(),
				#chats > 0 and dropdown {
					icon = "history",
					value = if active_chat then "History" else `{#chats} chats`,
					selected = active_chat,
					options = history_options(chats),
					open = state.history_open,
					toggle = { history_open = not state.history_open },
					dismiss = { history_open = false },
					event = "pick_chat",
					side = "bottom",
					width = 280,
				},
				ui.row {
					class = "top-icon-btn",
					width = 34,
					height = 34,
					shrink = false,
					align = "center",
					justify = "center",
					tooltip = "New chat",
					msg = "new-chat",
					ui.icon { name = "square-pen", size = "title" },
				},
				ui.row {
					class = "top-icon-btn",
					width = 34,
					height = 34,
					shrink = false,
					align = "center",
					justify = "center",
					tooltip = "Close (⌘J)",
					msg = "close",
					ui.icon { name = "close", size = "large" },
				},
			},
			state.note and ui.row {
				class = "chat-context-bar",
				align = "center",
				shrink = false,
				ui.icon { name = "file-text", size = "small", class = "muted" },
				ui.text { `Sees {state.note}`, class = "chat-note", truncate = true },
			},
			body,
		}
	end,
}
