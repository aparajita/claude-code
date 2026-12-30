# Worktree

Manage git worktrees with consistent naming and directory placement conventions. Keeps all worktrees in a sibling directory (`../<project>-worktrees/`) and enforces a standard branch naming pattern.

## Features

- **Consistent naming** — worktrees and branches follow a `<slugified-name>` convention
- **Sibling directory layout** — all worktrees live in `../<project>-worktrees/`, out of the project root
- **Interactive menus** — selection menus and confirmation prompts powered by [gum](https://github.com/charmbracelet/gum)
- **Uniqueness validation** — rejects names that conflict with an existing worktree or branch
- **Uncommitted change copying** — optionally copies all uncommitted changes into the new worktree via `git stash`, while leaving the original directory unchanged
- **Extra file copying** — copies the git-ignored files listed in `.worktree-files` into a new worktree, and the changed ones back on merge
- **Project commands** — runs the commands in `.worktree-commands` before or after a worktree command
- **MCP server copying** — reads project MCP server config from `~/.claude.json` and copies every server to the new worktree
- **JetBrains IDE integration** — automatically opens the worktree in the IDE when a `.idea` directory is detected
- **Tested merges** — rebases onto the main branch, runs the project's tests on the rebased tree, and merges only if they pass
- **Mid-development updates** — `update` applies the same rebase-and-test gate without merging
- **Context-aware abort/update/merge** — auto-detects the current worktree; shows a selection list when run from the main directory

## Requirements

- `git`
- `gum` — `brew install gum`
- `jq` — `brew install jq`

## Installation

1. Add the shell function to your `~/.zshrc` or `~/.bashrc`:

   ```bash
   worktree() { source /path/to/commands/worktree/worktree.sh "$@"; }
   ```

   Replace `/path/to/commands/worktree/worktree.sh` with the actual absolute path.

2. Reload your shell:

   ```bash
   source ~/.zshrc   # or ~/.bashrc
   ```

### Optional preferences

Create `~/.worktree-settings` to set persistent preferences:

```bash
# ~/.worktree-settings
OPEN_JETBRAINS_IDE=true  # always open JetBrains IDE after creating a worktree
WT_TEST_CMD='make test'  # test command for update and merge, in every project
```

`OPEN_JETBRAINS_IDE` is also set automatically when you answer the post-create prompt.

## Key Concepts

**Worktree directory**: a sibling to the project root — `../<project-name>-worktrees/`
- Example: `../claude-code-worktrees/`

**Worktree path**: `<worktree-dir>/<slugified-name>`
- Example: `../claude-code-worktrees/user-authentication`

**Branch name**: `<slugified-name>`
- Example: `user-authentication`

**Slugification**: name joined with hyphens, lowercased, non-alphanumeric characters (except hyphens) stripped.

## Command Reference

### Creating

**`create [name...]`** (alias: `start`; default when no command given)

Create a new worktree and branch. Prompts interactively for a name if not provided on the command line.

- Validates that the name is unique before proceeding
- Optionally copies uncommitted changes into the new worktree
- Copies the project's [extra files](#extra-files) into the new worktree
- Selects base branch automatically when only one exists; shows a selection menu otherwise
- With `--base <branch>` before the command, cuts the worktree from that branch and shows no menu
- Copies all project MCP servers to the new worktree
- **cds into the new worktree on completion**

```bash
worktree create feat/user authentication  # directory: ../claude-code-worktrees/feat-user-authentication, branch: feat/user-authentication
worktree feat/user-authentication   # same — create is the default
worktree create  # fully interactive
worktree --base develop create my-feature  # no base branch menu
worktree  # same — create is the default
```

### Managing

**`abort`**

Remove a worktree and delete its branch without merging.

- If run from inside a worktree, uses it automatically
- Closes the JetBrains project first, the same way as `merge`; if that fails, nothing is removed
- If run from the main directory, presents a selection list
- Prompts for confirmation before deleting
- **cds back to the main directory on completion**

```bash
worktree abort
```

**`update`** (alias: `rebase`)

Bring a worktree branch up to date: rebase it onto the main branch and run the project's [test gate](#test-gate) on the result. Does not merge.

- If run from inside a worktree, uses it automatically
- If run from the main directory, presents a selection list
- Rebases, then tests; a failure leaves the rebase in place so you can fix forward
- Leaves the worktree and branch alone — nothing is merged or removed

Run it whenever the main branch has moved. A branch cut before another branch landed can be green on its own and red once rebased, and updating regularly means that surfaces while its cause is still just the rebase.

```bash
worktree update
```

**`merge`**

Rebase a worktree branch onto the main branch, run the [test gate](#test-gate) on the rebased tree, and merge only if it passes — then clean up.

- If run from inside a worktree, uses it automatically
- If run from the main directory, presents a selection list
- If the worktree was opened in IntelliJ IDEA (it has `.idea/workspace.xml`), closes its project first with `close-ide-project.sh`, which sits beside `worktree.sh`; if that fails, nothing is merged. This takes over the screen for a moment, needs the screen unlocked, and needs the Accessibility permission of macOS for the terminal app. Off macOS, asks you to close the project
- `merge`, `abort` and `clean` discard uncommitted changes to `.idea/*.iml` files, which the IDE generates, before they start (a committed file goes back to its committed content, a new one is deleted); `merge` and `clean` do so again after closing. Untracked ones do not block `update`
- Rebases first (a no-op when already current), aborts on conflicts
- Tests the rebased tree; on failure nothing is merged and nothing is removed
- Copies changed [extra files](#extra-files) back to the main directory
- Removes the worktree directory and deletes the branch on success
- **cds back to the main directory on completion**

```bash
worktree merge
```

**`cleanup`**

Find and remove worktree leftovers. Checks four things:

1. **Stale git registrations** — worktrees git tracks but whose directories no longer exist on disk. Offers to remove each one with its branch and stashes, warning first if the branch has commits that are not in main.
2. **Merged worktrees** — registered worktrees whose branches are already merged into main (e.g. merged via a GitHub PR). Offers to remove the directory and delete the branch. Discards `.idea/*.iml` changes and closes the JetBrains project, the same way as `merge`, and stops if closing fails. Keeps a worktree that has uncommitted changes or untracked files. Copies changed [extra files](#extra-files) back first.
3. **Orphaned directories** — directories inside the worktree base folder (`../<project>-worktrees/`) that aren't registered with git. Offers to delete them.
4. **Orphaned stashes** — stashes made on a branch that no longer exists. Offers to drop them.

Each item requires individual confirmation before removal. Locked worktrees are left alone. If run from inside a worktree that gets cleaned up, automatically cds to the main directory.

```bash
worktree cleanup
```

### Test gate

`update` and `merge` both run the project's tests on the rebased tree before doing anything irreversible.

This exists because the merge is a fast-forward, so the tree that lands on the main branch is the *post-rebase* tree — and nothing else tests that. Two branches can each be green alone and red once they share a tree, with no textual conflict for git to report. Git's own `pre-merge-commit` hook cannot cover it either: it only fires when a merge commit is created, and a fast-forward creates none.

The test command is resolved in this order:

1. `WT_TEST_CMD` in the environment or `~/.worktree-settings`
2. a `.worktree-test` file holding the command

A project with neither configured skips the tests and says so, so this is opt-in per project and changes nothing for projects that ignore it.

`.worktree-test` is read from the worktree being **tested**, not from the main one — it is part of the tree under test, so a branch that changes how the project is tested is honoured by its own gate. Commit it to the base branch so every worktree gets it.

```bash
# .worktree-test
./scripts/test.sh unit
```

The command runs from the worktree's own directory, via `bash`. It is trusted shell code, exactly like `~/.worktree-settings`, which is sourced.

### Extra files

Git leaves ignored files, such as a development database, out of a new worktree and out of a merge. List the ones a worktree needs in a `.worktree-files` file, one path per line from the project root:

```bash
# .worktree-files
data/development.sqlite3
.claude/settings.local.json
```

- `create` copies each file into the new worktree. A file that the project does not have is skipped.
- `merge` and `cleanup` copy a file back to the main directory only when the worktree changed it. When the main directory's copy changed too, they ask which one to keep; if you cancel, nothing is merged or removed.
- `abort` copies nothing back.
- A SQLite database with a `-journal` or `-wal` file that holds changes is in use: `create` warns and skips it, and `merge` stops before it merges anything.

The file is read from the worktree, so commit it to the base branch. List only files that git ignores: an untracked file stops `merge`.

### Project commands

A `.worktree-commands` file holds shell commands to run before or after `create`, `update`, `merge`, `abort` and `clean` (or `cleanup`). They go in sections, and one section can name several commands:

```bash
# .worktree-commands
[before merge, abort, clean]
./scripts/stop-server.sh

[after create]
npm install
```

| Section | Runs | In |
| --- | --- | --- |
| `before create` | once the name is accepted, before anything is made | the main directory |
| `after create` | when the worktree is complete | the worktree |
| `before update` | before the rebase | the worktree |
| `after update` | when the tests have passed | the worktree |
| `before merge`, `before abort`, `before clean` | before the worktree is changed or its files are copied back | the worktree |
| `after merge`, `after abort`, `after clean` | when the worktree is gone | the main directory |

- A section runs via `bash` and stops at its first command that fails. When a section before a command fails, the command stops too; after a command, a failure is only a warning.
- The commands can read `WT_MAIN_DIR`, `WT_WORKTREE_DIR` and `WT_BRANCH`.
- For `clean`, they run for each merged worktree it removes.
- A misspelled section stops the command before it starts.
- Commands before `update` and `merge` must leave no uncommitted changes in the worktree.

The file is read from the worktree, except before `create`, so commit it to the base branch. It is trusted shell code, exactly like `.worktree-test`.

### Navigating

**`list`**

Show all worktrees with their paths and branches.

```bash
worktree list
```

**`switch [partial-name]`**

Switch to a different worktree. Filters by partial name if provided; falls back to full list. **cds into the selected worktree.**

```bash
worktree switch auth
worktree switch       # show full list
```

### Flags

**`--step`**

Pause after each git operation and ask whether to continue. Pass it before the command name.

- Prints a green status line before each operation regardless of whether `--step` is active
- When active, shows a `Continue / Stop` prompt after each step
- Stopping mid-operation leaves the repository in whatever state the last completed step produced

```bash
worktree --step merge
worktree --step create my-feature
worktree --step abort
```

**`--ide-closed`**

State that the JetBrains project of the worktree is already closed, so `merge`, `abort` and `cleanup` neither close it nor ask you to close it. Pass it before the command name. Inside a worktree, `merge` then asks nothing, so a script can run it, unless an [extra file](#extra-files) changed in both directories.

```bash
worktree --ide-closed merge
```

### Help and Info

**`-h` / `--help`** — Display command reference

**`--version` / `-v`** — Display the script version

## Tips

- `abort`, `update` and `merge` work from inside a worktree **or** from the main directory
- When creating a worktree, uncommitted changes are copied (not moved) — the original directory is left unchanged
- Project MCP servers (from `~/.claude.json`) are always copied to the new worktree
