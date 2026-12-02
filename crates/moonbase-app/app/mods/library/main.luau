-- The Library layout: places and tags, a list of notes, the page (read and
-- edited in place), and a card of what links to it. Everything comes
-- from the notes provider: the mod asks for what it shows as live views
-- (`watch`), which the provider answers again whenever the vault changes.

local note_page = use "note-page"
local icon_button = use "icon-button"
local segmented = use "segmented"

type State = {
	section: string,
	note_type: string?,
	tag: string?,
	query: string,
	open: string?,
	tab: string,
	-- An enhance of the open note running, and what the last action said:
	-- `open` is a note to open from it (a conflict copy), `save` the note
	-- whose save failed.
	enhancing: boolean?,
	notice: { text: string, tone: string?, open: string?, save: string? }?,
	-- The first row of the list's window: a vault's notes come a page at a
	-- time, moved as the list scrolls.
	offset: number,
	-- The rows the list last showed, checked again as each page comes: a
	-- scroll past a page still on its way moves the window once it lands.
	seen: { first: number, last: number }?,
	views: { [string]: any },
}

-- Rows the list asks for at a time.
local PAGE = 200

local SECTIONS: { any } = {
	{ id = "inbox", label = "Inbox", icon = "inbox", folder = nil },
	{ id = "today", label = "Today", icon = "sun", folder = nil },
	{ id = "all", label = "All notes", icon = "layers", folder = "" },
	{ id = "notes", label = "Notes", icon = "file-text", folder = "notes" },
	{ id = "journal", label = "Journal", icon = "calendar", folder = "journal" },
	{ id = "wiki", label = "Wiki", icon = "book-open", folder = "wiki" },
	{ id = "raw", label = "Sources", icon = "archive", folder = "raw" },
	{ id = "files", label = "Files", icon = "paperclip", folder = nil },
}

local TYPE_ICONS: { [string]: IconName } = {
	person = "user",
	project = "folder",
	topic = "tag",
	concept = "bookmark",
	synthesis = "layers",
	architecture = "cpu",
	book = "book-open",
	article = "file-text",
	reference = "bookmark",
	term = "bookmark",
	tag = "hash",
	source = "archive",
	paper = "file-text",
}

local function type_icon(kind: string): IconName
	return TYPE_ICONS[string.lower(kind)] or "tag"
end

local function type_label(kind: string): string
	if #kind == 0 then
		return kind
	end
	return string.upper(string.sub(kind, 1, 1)) .. string.sub(kind, 2)
end

local function folder_of(section: string): string
	for _, entry in SECTIONS do
		if entry.id == section and entry.folder then
			return entry.folder
		end
	end
	return "notes"
end

-- The open note's views: its text, and what links to it.
local function note_watches(state: State): { any }
	if not state.open then
		return {}
	end
	return {
		{ to = "provider:notes", msg = { watch = { id = "note", kind = "note", path = state.open } } },
		{ to = "provider:notes", msg = { watch = { id = "context", kind = "context", path = state.open } } },
	}
end

-- The list's view: the section's notes, a dynamic type, kept files, or search.
local function list_watch(state: State): any
	local section = state.section
	local query = state.query
	local tag = state.tag
	local note_type = state.note_type
	local offset = state.offset
	local list: any
	if section == "files" and query == "" and not tag and not note_type then
		list = { id = "list", kind = "files", offset = offset, limit = PAGE }
	elseif query ~= "" or tag then
		local q = query
		if tag then
			q = `tag:{tag} {q}`
		end
		if note_type then
			q = `type:{note_type} {q}`
		end
		list = { id = "list", kind = "search", q = q, offset = offset, limit = PAGE }
	elseif note_type then
		list = { id = "list", kind = "by_type", type = note_type, offset = offset, limit = PAGE }
	else
		list = { id = "list", kind = "list", folder = folder_of(section), offset = offset, limit = PAGE }
	end
	return { to = "provider:notes", msg = { watch = list } }
end

-- Where the list's window should start so rows `first` to `last` are
-- there; nil when they are, or while a move is on its way.
local function window(view: any, offset: number, first: number, last: number): number?
	if not view or (view.offset or 0) ~= offset then
		return nil
	end
	local count = #(view.rows or {})
	local more = if view.total then view.total > offset + count else count >= PAGE
	if (first <= offset and offset > 0) or (last > offset + count and more) then
		local start = math.max(0, first - PAGE // 4)
		start -= start % 20
		if start ~= offset then
			return start
		end
	end
	return nil
end

-- The views this state needs, as messages to the provider. `again` asks
-- for answers already sent (after a reload, when the mod has none).
local function watches(state: State, again: boolean?): { any }
	local sends: { any } = { list_watch(state) }
	for _, send in note_watches(state) do
		table.insert(sends, send)
	end
	if again then
		for _, send in sends do
			send.msg.again = true
		end
	end
	return sends
end

local function open(state: State, path: string)
	if state.open == path and state.views.note then
		-- Already showing it: keep the page as it is.
		return state, {} :: { any }
	end
	state.open = path
	state.notice = nil
	state.views.note = nil
	state.views.context = nil
	local sends = note_watches(state)
	-- Asked again: the provider sends nothing for a view it has already
	-- answered unchanged (the same note opened again after another).
	for _, send in sends do
		send.msg.again = true
	end
	-- The agent chat works on the note in view.
	table.insert(sends, { to = "topic:moonbase/open", msg = { path = path } })
	return state, sends
end

-- A snippet or excerpt on one line: match marks and line breaks gone.
local function plain(text: string?): string
	local out = string.gsub(text or "", "[\1\2]", "")
	out = string.gsub(out, "%s+", " ")
	return out
end

-- A save's answer: the merged text for the note it was for, and what the
-- user must know: a write that failed (kept and tried again), a conflict.
local function saved(state: State, msg: any)
	local note: any = state.views.note
	if not msg.ok then
		local where = if msg.path == state.open then "" else ` {msg.path}`
		state.notice = {
			text = `Not saved{where}: {msg.error or "the write failed"}{if msg.kept then " (trying again)" else ""}`,
			tone = "danger",
			save = msg.path,
			open = if msg.path == state.open then nil else msg.path,
		}
		return
	end
	if state.notice and state.notice.save == msg.path then
		state.notice = nil
	end
	if msg.outcome == "merged" and note and note.path == msg.path and msg.path == state.open and type(msg.text) == "string" then
		note.text = msg.text
	elseif msg.outcome == "conflict" and msg.copy then
		state.notice = { text = `Also changed elsewhere: their version is in {msg.copy}`, tone = "warning", open = msg.copy }
	end
end

-- What the last action said, in the page's header; a click opens the note
-- it names.
local function notice_row(notice: any): Element?
	if not notice then
		return nil
	end
	return ui.row {
		class = "head-notice",
		align = "center",
		max_width = 420,
		msg = if notice.open then { open = notice.open } else nil,
		tooltip = if notice.open then `Open {notice.open}` else notice.text,
		notice.tone and ui.icon { if notice.tone == "danger" then "circle-alert" else "triangle-alert", tone = notice.tone :: any, size = "small" },
		ui.text { notice.text, tone = (notice.tone or "muted") :: any, size = "small", truncate = true },
	}
end

local function sidebar(state: State, notes: any)
	local counts = notes.counts or {}
	local rows: { Element } = {}
	for _, section in SECTIONS do
		local count = if section.id == "files"
			then counts.files
			elseif section.folder then counts[if section.folder == "" then "all" else section.folder]
			else nil
		table.insert(
			rows,
			ui.row {
				class = "nav-row",
				selected = state.section == section.id and not state.tag and not state.note_type,
				align = "center",
				msg = { section = section.id },
				ui.icon { section.icon :: any, class = "nav-icon" },
				ui.row { grow = true, gap = "none", ui.text { section.label } },
				count and count > 0 and ui.text { `{count}`, class = "nav-count" },
			}
		)
	end
	local types_rows: { Element } = {}
	for index, entry in notes.types or {} do
		if index > 10 then
			break
		end
		table.insert(
			types_rows,
			ui.row {
				class = "nav-row",
				selected = state.note_type == entry.kind,
				align = "center",
				msg = { note_type = entry.kind },
				ui.icon { type_icon(entry.kind) :: any, class = "nav-icon" },
				ui.row { grow = true, gap = "none", ui.text { type_label(entry.kind), truncate = true } },
				ui.text { `{entry.count}`, class = "nav-count" },
			}
		)
	end
	local tags: { Element } = {}
	for index, tag in notes.tags or {} do
		if index > 10 then
			break
		end
		table.insert(
			tags,
			ui.row {
				class = "nav-row",
				selected = state.tag == tag.tag,
				align = "center",
				msg = { tag = tag.tag },
				ui.icon { "hash", class = "nav-icon" },
				ui.row { grow = true, gap = "none", ui.text { tag.tag, truncate = true } },
				ui.text { `{tag.count}`, class = "nav-count" },
			}
		)
	end
	local import = notes.import
	local importing = import and import.running
	return ui.column {
		grow = true,
		gap = "none",
		ui.row { height = 52, drag = true, shrink = false },
		ui.row {
			class = "nav",
			ui.row {
				class = "search-box",
				grow = true,
				align = "center",
				ui.icon { "search", class = "muted" },
				ui.input { id = "library-search", value = state.query, placeholder = "Search", change = { query = true }, keys = { escape = { query = true, clear = true } }, grow = true, class = "bare-input" },
			},
		},
		ui.column {
			grow = true,
			scroll = true,
			gap = "none",
			ui.column { class = "nav", table.unpack(rows) },
			#types_rows > 0 and ui.text { "Types", class = "nav-heading" },
			#types_rows > 0 and ui.column { class = "nav", table.unpack(types_rows) },
			#tags > 0 and ui.text { "Tags", class = "nav-heading" },
			#tags > 0 and ui.column { class = "nav", table.unpack(tags) },
		},
		import and ui.column {
			padding = "normal",
			gap = "small",
			ui.text {
				if importing then `{import.phase} {import.done}/{import.total}` elseif import.error then import.error else `Imported {import.report and import.report.created_count or 0} notes from Notes.app`,
				class = "muted small",
				wrap = true,
			},
		},
		ui.row {
			padding = "normal",
			align = "center",
			ui.icon { "book-open", class = "muted" },
			ui.row { grow = true, gap = "none", ui.text { if notes.vault then `{notes.vault.name} · {counts.all or 0}` else "No vault", class = "muted small", truncate = true } },
			icon_button { icon = "paperclip", tooltip = "Ingest a file into Sources", msg = "ingest" },
			icon_button { icon = "download", tooltip = "Import from Notes.app", msg = "import", disabled = importing },
		},
	}
end

-- Rows of the note list: title, a line of excerpt, the path.
local ROW_HEIGHT = 84

local function top_action(icon: string, tooltip: string, msg: any, danger: boolean?): Element
	return ui.row {
		class = if danger then "top-icon-btn-danger" else "top-icon-btn",
		width = 36,
		height = 36,
		shrink = false,
		align = "center",
		justify = "center",
		tooltip = tooltip,
		msg = msg,
		ui.icon { name = icon :: any, size = "title" },
	}
end

local function list(state: State)
	local view = state.views.list or {}
	local is_files = state.section == "files" and state.query == "" and not state.tag and not state.note_type
	local searching = state.query ~= "" or state.tag ~= nil
	local rows: { any } = view.rows or {}
	local offset: number = view.offset or 0
	-- The whole list, of which only a page is loaded; a search, which
	-- knows no total, grows by a row while pages keep coming full.
	local count: number = view.total or (offset + #rows + (if #rows >= PAGE then 1 else 0))
	local title = if state.note_type
		then type_label(state.note_type)
		elseif state.tag then `#{state.tag}`
		elseif searching then "Search"
		else "Notes"
	for _, section in SECTIONS do
		if section.id == state.section and not searching and not state.note_type then
			title = section.label
		end
	end
	return ui.column {
		class = "card",
		grow = true,
		gap = "none",
		ui.row {
			class = "card-head",
			align = "center",
			ui.row { grow = true, gap = "none", ui.text { title, class = "card-title" } },
			view.total and ui.text { `{view.total}`, class = "muted small" },
			is_files and top_action("paperclip", "Ingest a file", "ingest")
				or top_action("square-pen", "New note", "new"),
		},
		count == 0 and ui.column { padding = "large", ui.text { if is_files then "No kept binaries yet. Use File > Ingest File…" elseif searching then "Nothing found." else "No notes here yet.", class = "muted", wrap = true } },
		count > 0 and ui.list {
			id = "notes",
			count = count,
			row_height = ROW_HEIGHT,
			grow = true,
			range = { page = true },
			row = function(i)
				local item = rows[i - offset]
				if not item then
					-- Outside the page loaded: it comes as the window moves.
					return ui.column { class = "note-row", height = ROW_HEIGHT - 6, ui.text { "…", class = "muted" } }
				end
				if is_files then
					return ui.column {
						class = "note-row",
						selected = item.kept_in_path == state.open,
						msg = { open = item.kept_in_path },
						height = ROW_HEIGHT - 6,
						ui.text { item.label, class = "note-row-title", truncate = true },
						ui.text { `In {item.kept_in_title}{if item.month and item.month ~= "" then ` · {item.month}` else ""}`, class = "note-row-excerpt", truncate = true },
						ui.text { item.path, class = "muted small", truncate = true },
					}
				end
				return ui.column {
					class = "note-row",
					selected = item.path == state.open,
					msg = { open = item.path },
					height = ROW_HEIGHT - 6,
					ui.text { item.title, class = "note-row-title", truncate = true },
					ui.text { plain(item.excerpt or item.snippet), class = "note-row-excerpt", truncate = true },
					ui.text { item.path, class = "muted small", truncate = true },
				}
			end,
		},
	}
end

local function editor(state: State)
	local note = state.views.note
	return ui.column {
		class = "card",
		grow = true,
		gap = "none",
		ui.row {
			class = "card-head",
			align = "center",
			ui.row { grow = true, gap = "none", ui.text { state.open or "", class = "muted small", truncate = true } },
			notice_row(state.notice),
			state.open and ui.row {
				class = "head-action",
				align = "center",
				msg = if state.enhancing then nil else "enhance",
				tooltip = "Fetch page titles and site icons for this note's links",
				ui.icon { name = if state.enhancing then "loader-circle" else "sparkles", spin = state.enhancing == true, size = "large" },
				ui.text { if state.enhancing then "Enhancing…" else "Enhance" },
			},
			state.open and top_action("trash-2", "Move to the trash", "trash", true),
		},
		if note and note.text
			then ui.column { grow = true, scroll = true, note_page { id = "library", note = note } }
			else ui.column { grow = true, align = "center", justify = "center", ui.text { if state.open then "Opening…" else "Pick a note.", class = "muted" } },
	}
end

local function relation_groups(groups: { any }): { Element }
	local out: { Element } = {}
	for _, group in groups do
		local links: { Element } = {}
		for _, item in group.links or {} do
			table.insert(
				links,
				ui.row {
					class = "ref",
					align = "center",
					msg = if item.path then { open = item.path } else nil,
					ui.text { item.title, class = "ref-title", truncate = true },
				}
			)
		end
		if #links > 0 then
			table.insert(out, ui.column { gap = "small", ui.text { group.label, class = "section-label" }, table.unpack(links) })
		end
	end
	return out
end

local function context(state: State)
	local view = state.views.context or {}
	local rel_out = relation_groups(view.relations_out or {})
	local rel_in = relation_groups(view.relations_in or {})
	local embeds: { Element } = {}
	for _, ref in view.embeds_in or {} do
		table.insert(embeds, ui.column { class = "ref", msg = { open = ref.path }, ui.text { ref.title, class = "ref-title" }, ui.text { `Embed ({ref.mode})`, class = "muted small" } })
	end
	local refs: { Element } = {}
	for _, ref in view.backlinks or {} do
		table.insert(refs, ui.column { class = "ref", msg = { open = ref.path }, ui.text { ref.title, class = "ref-title" }, ui.text { ref.context, class = "ref-context", lines = 2 } })
	end
	local mentions: { Element } = {}
	for _, ref in view.mentions or {} do
		table.insert(
			mentions,
			ui.column {
				class = "ref",
				gap = "small",
				ui.row {
					align = "center",
					ui.row { grow = true, gap = "none", msg = { open = ref.path }, ui.text { ref.title, class = "ref-title", truncate = true } },
					state.open and ui.button { "Link", small = true, variant = "ghost", msg = { link_mention = ref.path }, tooltip = "Turn this unlinked mention into a [[wikilink]]" },
				},
				ui.text { plain(ref.snippet), class = "ref-context", lines = 2 },
			}
		)
	end
	local citations: { Element } = {}
	for _, cite in view.citations or {} do
		table.insert(
			citations,
			ui.column {
				class = "ref",
				ui.text { `[{cite.label}]{if cite.author then ` {cite.author}` else ""}`, class = "ref-title" },
				ui.text { cite.raw, class = "ref-context", lines = 2 },
			}
		)
	end
	local heads: { Element } = {}
	local info = view.info or {}
	for _, head in info.headings or {} do
		table.insert(heads, ui.text { head[2], class = "small", style = { padding = { 0, 0, 0, (head[1] - 1) * 12 } } })
	end
	local commits: { Element } = {}
	local history = view.history or {}
	local locks = view.locks or {}
	local lock_count = #(locks.blocks or {}) + #(locks.properties or {})
	for index, entry in history do
		local short = string.sub(entry.oid or "", 1, 7)
		table.insert(
			commits,
			ui.column {
				class = "ref",
				gap = "small",
				ui.row {
					align = "center",
					ui.row { grow = true, gap = "none", ui.text { entry.author_name or "Unknown", class = "ref-title", truncate = true } },
					ui.text { short, class = "muted small" },
					index > 1 and state.open and ui.button { "Restore", small = true, variant = "ghost", msg = { restore = entry.oid }, tooltip = "Restore this version as a new commit" },
				},
				ui.text { entry.message or "", class = "ref-context", lines = 2 },
			}
		)
	end
	local body
	if state.tab == "outline" then
		body = ui.column { gap = "small", #heads == 0 and ui.text { "No headings.", class = "muted small" }, table.unpack(heads) }
	elseif state.tab == "history" then
		body = ui.column {
			gap = "small",
			lock_count > 0 and ui.text { `{lock_count} human-locked blocks/properties`, class = "muted small" },
			#commits == 0 and ui.text { "No git history for this note yet.", class = "muted small" },
			table.unpack(commits),
		}
	else
		local sections_el: { Element } = {}
		for _, el in rel_out do
			table.insert(sections_el, el)
		end
		for _, el in rel_in do
			table.insert(sections_el, el)
		end
		if #embeds > 0 then
			table.insert(sections_el, ui.column { gap = "small", ui.text { "Embedded in", class = "section-label" }, table.unpack(embeds) })
		end
		table.insert(
			sections_el,
			ui.column { gap = "small", ui.text { "Backlinks", class = "section-label" }, #refs == 0 and ui.text { "Nothing links here yet.", class = "muted small" }, table.unpack(refs) }
		)
		if #mentions > 0 then
			table.insert(sections_el, ui.column { gap = "small", ui.text { "Unlinked mentions", class = "section-label" }, table.unpack(mentions) })
		end
		if #citations > 0 then
			table.insert(sections_el, ui.column { gap = "small", ui.text { "Sources", class = "section-label" }, table.unpack(citations) })
		end
		body = ui.column { gap = "large", table.unpack(sections_el) }
	end
	return ui.column {
		class = "card",
		grow = true,
		gap = "none",
		ui.row {
			class = "card-head",
			segmented {
				small = true,
				grow = true,
				event = "tab",
				selected = state.tab,
				options = {
					{ id = "links", label = "Links", count = #refs },
					{ id = "outline", label = "Outline", count = nil },
					{ id = "history", label = "History", count = #commits },
				} :: { any },
			},
		},
		ui.column { grow = true, scroll = true, padding = "large", body },
	}
end

return mod {
	title = "Library",

	init = function(previous: State?): (State, { any })
		local state: State = previous or { section = "notes", query = "", tab = "links", offset = 0, views = {} }
		-- Views come again from the provider; keep none from before.
		state.views = {}
		state.enhancing = nil
		state.notice = nil
		state.offset = 0
		state.seen = nil
		return state, watches(state, true)
	end,

	update = function(state: State, msg)
		if type(msg) ~= "table" then
			if msg == "new" then
				return state, { { to = "provider:notes", msg = { create = { path = "notes/Untitled.md", text = "", unique = true }, id = "new" } } }
			elseif msg == "enhance" and state.open then
				state.enhancing = true
				state.notice = nil
				return state, { { to = "provider:notes", msg = { enhance = { path = state.open }, id = "enhance" } } }
			elseif msg == "trash" and state.open then
				local path = state.open
				state.open = nil
				state.views.note = nil
				return state, { { to = "provider:notes", msg = { trash = path, id = "trash" } } }
			elseif msg == "ingest" then
				return state, { { to = "app:pick", msg = { kind = "open", prompt = "Choose a file (PDF, image, document) to ingest into Sources", reply = { picked_ingest = true } } } }
			elseif msg == "import" then
				return state, { { to = "provider:notes", msg = { import = { source = "apple-notes" }, id = "import" } } }
			elseif msg == "import-export" then
				-- The folder Notes.app exported to (File > Export as > Markdown):
				-- its bodies and attachments, with Notes.app's folders and dates.
				return state, { { to = "app:pick", msg = { kind = "folder", prompt = "Choose the folder of Notes.app's Markdown export", reply = { picked_export = true } } } }
			end
			return
		end
		if msg.picked_ingest then
			if msg.paths and msg.paths[1] then
				return state, { { to = "provider:notes", msg = { ingest = { file_path = msg.paths[1] }, id = "ingest" } } }
			end
			return
		end
		if msg.picked_export then
			if msg.paths and msg.paths[1] then
				return state, { { to = "provider:notes", msg = { import = { source = "apple-notes", export = msg.paths[1] }, id = "import" } } }
			end
			return
		end
		if msg.view then
			local data = msg.data
			local current = state.views[msg.view]
			-- An answer for the note open before this one, still on its way.
			if (msg.view == "note" or msg.view == "context") and data and data.path and data.path ~= state.open then
				return
			end
			-- The editor's own save coming back carries no text: keep ours.
			if data and data.own and current then
				data.text = current.text
			end
			state.views[msg.view] = data
			-- The page came: if the list scrolled on meanwhile, move again.
			local moves: { any } = {}
			local seen = state.seen
			if msg.view == "list" and seen then
				local start = window(data, state.offset, seen.first, seen.last)
				if start then
					state.offset = start
					moves = { list_watch(state) }
				end
			end
			if msg.view == "resolve" and data then
				-- Asked once: stop it, or later changes would open it again.
				local stop: any = { to = "provider:notes", msg = { unwatch = "resolve" } }
				if data.path then
					local _, sends = open(state, data.path)
					table.insert(sends, stop)
					return state, sends
				end
				local create: any = { to = "provider:notes", msg = { create = { path = `notes/{data.target}.md`, text = "" }, id = "create-link" } }
				return state, { stop, create }
			end
			if msg.view == "list" and not state.open and data and data.rows and data.rows[1] then
				local _, sends = open(state, data.rows[1].path)
				table.move(moves, 1, #moves, #sends + 1, sends)
				return state, sends
			end
			if #moves > 0 then
				return state, moves
			end
			return
		end
		if msg.reply ~= nil then
			if msg.action == "save" then
				saved(state, msg)
			elseif msg.action == "enhance" then
				state.enhancing = nil
				local done = `{msg.titled or 0} titles, {msg.icons or 0} icons`
				if not msg.ok then
					state.notice = { text = msg.error or "Enhance failed", tone = "danger" }
				elseif msg.conflict then
					-- The note changed meanwhile where the titles went: both kept.
					state.notice = { text = `{done}; also changed elsewhere: their version is in {msg.conflict}`, tone = "warning", open = msg.conflict }
				else
					state.notice = { text = done }
				end
			elseif msg.ok == false then
				state.notice = { text = msg.error or `{msg.action or "That"} failed`, tone = "danger" }
			elseif (msg.action == "create" or msg.action == "today") and msg.path then
				return open(state, msg.path)
			elseif msg.action == "ingest" and msg.source_path then
				state.notice = { text = `Ingested into {msg.source_path}`, open = msg.source_path }
				return open(state, msg.source_path)
			elseif msg.action == "restore" and msg.ok then
				state.notice = { text = "Restored version as a new commit" }
			end
			return
		end
		if msg.page then
			state.seen = { first = msg.first or 1, last = msg.last or 1 }
			local start = window(state.views.list, state.offset, msg.first or 1, msg.last or 1)
			if start then
				state.offset = start
				return state, { list_watch(state) }
			end
			return
		end
		if msg.section then
			state.section = msg.section
			state.note_type = nil
			state.tag = nil
			state.query = ""
			state.offset = 0
			state.seen = nil
			if msg.section == "inbox" then
				return open(state, "inbox.md")
			elseif msg.section == "today" then
				return state, { { to = "provider:notes", msg = { today = true, id = "today" } } }
			end
			return state, watches(state)
		elseif msg.note_type then
			state.note_type = if state.note_type == msg.note_type then nil else msg.note_type
			state.tag = nil
			state.offset = 0
			state.seen = nil
			return state, watches(state)
		elseif msg.tag then
			state.tag = if state.tag == msg.tag then nil else msg.tag
			state.offset = 0
			state.seen = nil
			return state, watches(state)
		elseif msg.restore and state.open then
			return state, { { to = "provider:notes", msg = { restore = { path = state.open, oid = msg.restore }, id = "restore" } } }
		elseif msg.link_mention and state.open then
			return state, { { to = "provider:notes", msg = { link_mention = { path = msg.link_mention, target = state.open }, id = "link-mention" } } }
		elseif msg.query then
			state.query = if msg.clear then "" else msg.value or ""
			state.offset = 0
			state.seen = nil
			return state, watches(state)
		elseif msg.open then
			return open(state, msg.open)
		elseif msg.tab then
			state.tab = msg.tab
		elseif msg.edit and state.open then
			if state.views.note then
				state.views.note.text = msg.value
			end
			-- `base`: the text the edit was made on, merged with changes since.
			return state, { { to = "provider:notes", msg = { save = { path = state.open, text = msg.value, base = msg.base }, id = "save" } } }
		elseif msg.msg == "link" and type(msg.url) == "string" then
			local target = string.match(msg.url, "^note:(.*)$")
			if target then
				return state, { { to = "provider:notes", msg = { watch = { id = "resolve", kind = "resolve", target = target, from = state.open or "" } } } }
			end
			return state, { { to = "app:open", msg = msg.url } }
		end
	end,

	view = function(state: State, app)
		local notes = app.notes
		if not notes then
			return ui.column { grow = true, align = "center", justify = "center", ui.text { "Opening the vault…", class = "muted" } }
		end
		if not notes.available then
			return ui.column { grow = true, align = "center", justify = "center", ui.text { notes.reason or "No vault.", class = "muted" } }
		end
		return ui.hsplit {
			id = "library",
			divider = false,
			ui.pane { size = 236, fixed = true, sidebar(state, notes) },
			ui.pane { size = 320, fixed = true, class = "card-pane", ui.column { grow = true, gap = "none", ui.row { height = 12, drag = true, shrink = false }, list(state) } },
			ui.pane { class = "card-pane", ui.column { grow = true, gap = "none", ui.row { height = 12, drag = true, shrink = false }, editor(state) } },
			ui.pane { size = 300, fixed = true, class = "card-pane-last", ui.column { grow = true, gap = "none", ui.row { height = 12, drag = true, shrink = false }, context(state) } },
		}
	end,
}
