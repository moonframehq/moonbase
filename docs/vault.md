# The Moonbase vault format

This is the contract between your files, the notes engine
(`crates/moonframe-notes` in [Moonframe](https://github.com/moonframehq/moonframe)),
the app, and any agent that edits the vault.
It is Obsidian's format. Whatever Obsidian reads, we read; whatever we
write, Obsidian reads.

The rationale behind it is in [docs/plan.md](plan.md).

## 1. The files are the truth

- A vault is a folder of UTF-8 markdown files (`.md`) and their
  attachments.
- Everything the app derives (the index, search, the link graph) lives in
  the cache folder (`~/.cache/commonplace/<hash of the vault's path>/`),
  outside the vault and whatever syncs it, and can be deleted at any time.
- `.commonplace/` in the vault holds only the write journal and the trash.
- The engine only ever reads files into the index. It never edits the
  index directly: every change is a file write, which is then indexed
  again.
- App state (folded blocks, open tabs, scroll position) is never written
  into notes.

## 2. Layout

Folders express **lifecycle and ownership**; `type:` frontmatter expresses
**semantic kind** (supertags such as `person`, `project`, `topic`, `book`,
`term`, `tag`). Setting or changing `type:` never forces a file move.

```
AGENTS.md            how the LLM keeps the wiki (the schema); the human edits it
index.md             catalog of wiki pages, kept by the LLM
log.md               append-only record of agent runs, kept by the LLM
inbox.md             the append-and-review note: newest at the top
journal/             daily notes, journal/YYYY-MM-DD.md (## Notes + auto ## Changes)
notes/               your own notes
raw/                 immutable sources: clipped, imported, binary source cards (sources/ also recognized)
attachments/YYYY/MM/ content-addressed binaries (<sha256>.<ext>), gitignored & immutable
raw/assets/          legacy imported attachments (also indexed in Files)
wiki/                pages the LLM writes (human-edited blocks/properties stay locked)
.commonplace/        the write journal and the trash; gitignored
.git/                auto-initialized pure-Rust gitoxide history per node
```

- Only `.commonplace/` is required. An imported or existing vault with
  other folders works: each folder is treated as `notes/` unless settings
  map it.
- `.obsidian/` is left alone. Existing `.git/` repositories are respected
  as-is; vaults without `.git/` are auto-initialized on `main` with a safe
  `.gitignore` keeping `.commonplace/`, `.obsidian/`, `.trash/`,
  `attachments/`, and `raw/assets/` out of git history.

## 3. Ownership

| Path | Owner | What an agent may do |
| --- | --- | --- |
| `wiki/`, `index.md`, `log.md` | llm | write |
| `raw/` | source | add new files on ingest; never change an existing one |
| everything else | human | propose a change; the human accepts or rejects it |

A frontmatter key `owner: human | llm` overrides the folder for that one
note.

## 4. A note

- Its file name, minus `.md`, is its **title**. A `title:` in the
  frontmatter is shown instead, but links still resolve by file name and
  aliases, as in Obsidian.
- **Frontmatter** is optional YAML between `---` lines at the very top.
  Known keys:

  | Key | Meaning |
  | --- | --- |
  | `id` | a ULID, written when the app creates the note; never changes on a rename |
  | `aliases` | other titles that resolve to it |
  | `tags` | list or string, without `#` |
  | `type` | a free word (`concept`, `person`, `book`), our "supertag" |
  | `created`, `updated` | ISO dates |
  | `source` | a link or URL the note came from |
  | `owner` | see section 3 |

  Any other key is a property, kept as written. Values are YAML scalars,
  lists, or `"[[links]]"`.

## 5. Inline syntax

| Syntax | Meaning |
| --- | --- |
| `[[Title]]` | link to a note |
| `[[Title\|text]]` | link shown as `text` |
| `[[Title#Heading]]` | link to a heading |
| `[[Title#^ab12cd]]` | link to a block |
| `[[#Heading]]` | link within the same note |
| `![[Title]]`, `![[Title#Heading]]`, `![[Title#^id]]`, `![[Title\|summary]]` | embed (transclusion; `\|summary` shows description + opening block) |
| `![[raw/assets/x.png]]`, `![alt](../attachments/2026/12/<sha>.png)` | image / kept binary |
| `[paper.pdf](../attachments/2026/12/<sha>.pdf)` | kept binary file (indexed in Files) |
| `[text](https://…)`, `[text](Other%20note.md)` | markdown links, both resolved |
| `#tag`, `#tag/nested`, `tagged: ["[[Tag]]"]` | inline tags & first-class tag nodes |
| ` ^ab12cd` at the end of a block | block anchor: 1–32 of `a-z 0-9 -` (minted lazily on reference/edit) |
| `[^1]: Author · [Title](https://…)` | citation footnote (indexed under Sources) |
| `- [ ] task`, `- [x] done` | tasks |
| `> [!note] Title` | callout |
| `%% comment %%` | hidden comment |

Links, tags and anchors inside code spans, code blocks and comments
don't count. In frontmatter, `[[links]]` in property values count (as in
Obsidian) and tags come only from the `tags` key.

## 6. Resolving a link

`[[Target]]` resolves in this order, case-insensitively:

1. a path relative to the vault root (with or without `.md`)
2. a path relative to the linking note's folder (`../wiki/Target.md`),
   the way markdown links are usually written
3. a file name
4. an alias, only when no file name matches

`Target#Heading` and `Target#^block` lead to Target; `#Heading` stays in
the linking note.

When several notes match, the one closest to the linking note's folder
wins, then the shortest path. The engine reports the ambiguity, and the
app offers to rewrite the link as a path. An unresolved link is a
**dangling link**, listed as a page that doesn't exist yet, as in
Obsidian.

## 7. Blocks and the outliner

- A block is a paragraph, a list item (with its children), a heading's
  line, a quote or a fence.
- Outline mode (the journal, the inbox, any list) edits list items as an
  outline: indent, outdent, move, zoom, fold. The file stays a plain
  markdown list: two-space or tab indentation, as it was written.
- A block gets a `^id` anchor only when something links to it. The app
  adds the anchor at the moment the link is made.
- Folding is app state and is never written into the file.

## 8. Daily notes and the inbox

- `journal/YYYY-MM-DD.md`. An Obsidian `.obsidian/daily-notes.json`
  folder or format is honoured on import.
- `inbox.md` holds a list of captures, newest first.
  - Review moves an item to the top (keep), into a note (make note), into
    a task, or leaves it (let it sink).
  - Each item is a list block, so it can be linked like any other.

## 9. The agent's files

- **`log.md`**: each entry starts `## [YYYY-MM-DD] <op> | <title>`. `op` is
  one of `ingest`, `query`, `lint`, `review`. A short body follows: the
  pages touched, and the commit.
- **`index.md`**: one section per category. Each entry is
  `- [[Page]]: one-line summary`.
- **`AGENTS.md`**: the schema. A template is written into a new vault, and
  you and the agent refine it together.
- **Commits**: each run is one git commit when the vault is a git
  repository, with the message `<op>: <title>`.

## 10. Writes

- Every write goes to the journal (`.commonplace/journal/`), then to a
  temporary file, then an atomic rename.
- A write carries the hash of the text it started from. If the file
  changed on disk since then, there are two cases:
  - the changes don't overlap: merge them
  - they do: keep both, the other version as `Title (conflict YYYY-MM-DD
    HHMM).md`, and show the conflict
- Each editor's write carries its own starting text, so two views of one
  note (two layouts, two windows) merge with each other as with any other
  editor.
- An edit is written once typing stops, and at once when the app quits. A
  write that fails is kept and tried again, and the page says it was not
  saved until it is.
- A rename rewrites every link to the note in one journaled batch, which
  is one undo step. A note moved to another folder takes its own relative
  links with it, and a note edited while the rename runs keeps its edit.
- Renaming a `##` section rewrites `[[Note#Old]]` and `![[Note#Old]]`
  references across the vault in one journaled batch and git commit.

## 11. History, Authorship Locks & Binaries

- **Per-node git history (`gitoxide`):** Every vault mutation commits the
  touched Markdown paths with an actor author (`You`, `You (external editor)`,
  `Assistant`, `Capture`, `Import`, `Seed`). Per-node logs follow renames
  via frontmatter `id:` ULIDs, and restoring an earlier version creates a
  new commit without rewriting history.
- **History-derived locks:** Walking a note's git history determines who
  last changed each anchored `^block-id`, frontmatter property, individual
  link in a relation/tag list (`kept` vs `refused`), and `##` section.
  Human-authored items are locked against automated actors (`Assistant`,
  `Seed`), which append proposal notes instead of overwriting human words.
  No `locked:` flag is ever written into Markdown.
- **Automated Journal `## Changes`:** `journal/YYYY-MM-DD.md` keeps your
  own daily notes untouched and maintains a `## Changes` summary derived
  from that day's git commits (preserving any bullets you edit).
- **Content-addressed binaries:** Dropped or ingested files (PDFs, images,
  audio, documents) are stored once at
  `attachments/YYYY/MM/<sha256>.<ext>` outside git and never auto-deleted,
  so restored historical versions never lose their attachments. Ingesting a
  binary also writes an immutable companion source card under
  `raw/YYYY-MM-DD-<slug>.md` with metadata and optional extracted text for
  FTS5 search and agent citation.
