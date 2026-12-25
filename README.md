# evy-guard

The code that keeps EVY's agents in check on your Mac. EVY Desktop runs exactly these files around every agent run it starts (Claude Code, Codex, Hermes). The rest of EVY stays closed source; this part is public so you can read what it allows and blocks, in an afternoon, and check that your copy of EVY runs the same version.

## What it does

**1. A snapshot before every run, so you can undo it** (`snapshot.sh`)

Before an agent starts, EVY snapshots every folder the run may write to: the space's folder and the folders linked to the space. After the run it snapshots them again. The difference is what the run changed, and Undo this run puts every file back as it was.

- Each folder gets a hidden git repository of its own in `~/Library/Application Support/EVY/snapshots/`, with your folder as its work tree. Your own git repositories are never touched, and only what changed takes room.
- Files over 50 MB are left out, and the run's receipt names them as not covered by undo.
- Folders a build makes again by itself (`node_modules`, `.venv`, `.next` and the like) are left out.
- Putting a file back first moves whatever is there now into EVY's trash, so an undo can be undone too.
- EVY Desktop keeps snapshots, receipts and EVY's trash for 30 days.

**2. Deletes go to EVY's trash** (`bin/rm`, `bin/unlink`, `pre-tool-use.sh`)

When Claude Code runs a command that deletes files, EVY puts its own `rm` and `unlink` first on the command's path. They move each file into EVY's trash and write down where it was, so the receipt lists it and EVY can put it back. Temporary files and folders a build makes again are still deleted for real.

**3. A write fence** (`fence-profile.sh`, `pre-tool-use.sh`)

An agent may write only inside the run's folders. `fence-profile.sh` turns the run's folder list into a macOS sandbox profile, and EVY starts Claude Code inside it with `sandbox-exec`, so macOS itself refuses any other write, from any command the agent starts.

Writes are allowed in:

- the space's folder and the folders linked to the space
- the folder the run works in, and the git folders of those folders, so code can be committed
- any folder you allowed for this one task (the agent asks, you click Allow for this task)
- the run's own folder and its own trash folder inside EVY's app folder
- the places the agent itself needs to work: its own settings and session folders (`~/.claude`, `~/.codex`, `~/.hermes`), the caches of package managers and build tools, and temp folders

Never writable, whatever folders a run brings:

- EVY's own app folder (`~/Library/Application Support/EVY`): its plugin, the browser runs use, this guard, the runner's settings, and the snapshots and trash undo reads. Only the run's own two folders in it are open
- what Claude Code runs in every later session: `~/.claude/settings.json`, `~/.claude/settings.local.json`, `~/.claude/hooks`, and its plugins' code with the lists that say where each is (`~/.claude/plugins/cache`, `marketplaces`, `installed_plugins.json`, `known_marketplaces.json`)
- `~/Library`, `~/Library/Application Support`, `~/.claude` and `~/.claude/plugins` themselves cannot be moved or replaced, so none of the above can be moved aside and back

Everything else is refused: the rest of Documents, the Desktop, Downloads and the rest of your home folder. Reading and the network stay open in this version.

Codex gets the same folders through its own sandbox (`sandbox_mode = "workspace-write"` with those folders as writable roots), because macOS does not allow a sandbox inside another one.

**4. A second line inside Claude Code** (`pre-tool-use.sh`)

Claude Code calls this hook before every tool call. It:

- refuses a write with Claude Code's own file tools (Write, Edit, MultiEdit, NotebookEdit) outside the fence, and tells the agent which folder to ask you for
- refuses any connector tool whose name says delete, trash or remove (deleting an email, a Drive file, a calendar event)
- writes every command and file the agent used into the run's log, a record kept apart from the agent's own report, which EVY's receipt reads too
- changes nothing else

## What it does not do yet

- Hermes is not fenced yet: it runs its tools in a background program that outlives a single run. Its runs get snapshots and undo.
- Codex and Hermes deletes are not moved to EVY's trash; undo still brings their files back inside the snapshotted folders.
- Reads are not fenced, and the network is open.
- It runs on macOS. On other systems EVY runs agents without the fence.

## Check your copy

EVY Desktop's About window shows the guard's version and checksum. To get the same two lines from this repository:

```sh
git clone https://github.com/banzai2k/evy-guard
cd evy-guard
git checkout v1.1.0   # the version your About window shows
./checksum.sh
```

The checksum is the SHA-256 of the SHA-256 lines of the files EVY runs (`VERSION pre-tool-use.sh bin/rm bin/unlink fence-profile.sh snapshot.sh`), so one changed byte in any of them changes it. EVY Desktop also writes these files into `~/Library/Application Support/EVY/guard/` before a run, where you can read them as they run.

## Files

| File | What it is |
| --- | --- |
| `snapshot.sh` | Snapshot a folder before and after a run; put one file back |
| `fence-profile.sh` | The macOS sandbox profile for a run, from its folder list |
| `pre-tool-use.sh` | Claude Code's hook: the fence for its file tools, no connector deletes, the log |
| `bin/rm`, `bin/unlink` | Deletes that move files to EVY's trash |
| `checksum.sh` | Prints the version and checksum EVY Desktop's About shows |
| `VERSION` | The version |

Questions, or a hole you found: help@evy.so.

## License

MIT. See `LICENSE`.
