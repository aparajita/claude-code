# worktree.sh — Git worktree manager with interactive gum menus
#
# IMPORTANT: This script must be sourced (not executed) so that `cd` affects
# the calling shell. Add to ~/.zshrc or ~/.bashrc:
#
#   worktree() { source /path/to/worktree.sh "$@"; }

# ── Version ───────────────────────────────────────────────────────────────────
_WT_VERSION="3.1.0"

# ── Script location ───────────────────────────────────────────────────────────
# BASH_SOURCE[0] in bash, $0 in zsh (both give the sourced file's path)
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
  _WT_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
else
  _WT_SCRIPT_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
fi

# ── Dependencies ──────────────────────────────────────────────────────────────

_wt_check_deps() {
  local ok=true
  if ! command -v git &>/dev/null; then
    echo "worktree: 'git' is required but not found." >&2
    echo "  Install: https://git-scm.com" >&2
    ok=false
  fi
  if ! command -v gum &>/dev/null; then
    echo "worktree: 'gum' is required but not found." >&2
    echo "  Install: brew install gum   (macOS/Linux via Homebrew)" >&2
    echo "           https://github.com/charmbracelet/gum" >&2
    ok=false
  fi
  if ! command -v jq &>/dev/null; then
    echo "worktree: 'jq' is required but not found." >&2
    echo "  Install: brew install jq   (macOS/Linux via Homebrew)" >&2
    echo "           https://jqlang.github.io/jq/" >&2
    ok=false
  fi
  [[ "$ok" == true ]]
}

# Ensure required dependencies are available; offer to install via brew if missing
_wt_ensure_dependencies() {
  local required_deps=("gum" "jq")
  local missing_deps=()
  local dep

  for dep in "${required_deps[@]}"; do
    if ! command -v "$dep" &>/dev/null; then
      missing_deps+=("$dep")
    fi
  done

  # If all dependencies are present, return success
  if [[ ${#missing_deps[@]} -eq 0 ]]; then
    return 0
  fi

  # Check if brew is available
  if ! command -v brew &>/dev/null; then
    echo "The following tools are required but not found:" >&2
    for dep in "${missing_deps[@]}"; do
      echo "  - $dep" >&2
    done
    echo "Install them from: https://brew.sh" >&2
    return 1
  fi

  # Ask user if they want to install missing dependencies
  local deps_list
  deps_list=$(printf '%s\n' "${missing_deps[@]}" | tr '\n' ' ' | sed 's/ $//')

  if _wt_confirm "The following tools are necessary: $deps_list. Install them?"; then
    for dep in "${missing_deps[@]}"; do
      brew install "$dep" || {
        echo "Failed to install $dep." >&2
        return 1
      }
    done
    return 0
  else
    echo "Exiting, the following tools are required: $deps_list"
    return 1
  fi
}

# ── Settings ──────────────────────────────────────────────────────────────────

_wt_load_settings() {
  # Gum color defaults (ANSI color numbers; override in ~/.worktree-settings)
  # Prompts/headers → magenta (5), cursors/indicators → white (7)
  export GUM_CHOOSE_HEADER_FOREGROUND="${GUM_CHOOSE_HEADER_FOREGROUND:-5}"
  export GUM_CHOOSE_CURSOR_FOREGROUND="${GUM_CHOOSE_CURSOR_FOREGROUND:-7}"
  export GUM_CHOOSE_SELECTED_FOREGROUND="${GUM_CHOOSE_SELECTED_FOREGROUND:-7}"
  export GUM_CONFIRM_PROMPT_FOREGROUND="${GUM_CONFIRM_PROMPT_FOREGROUND:-5}"
  export GUM_CONFIRM_SELECTED_BACKGROUND="${GUM_CONFIRM_SELECTED_BACKGROUND:-4}"
  export GUM_CONFIRM_SELECTED_FOREGROUND="${GUM_CONFIRM_SELECTED_FOREGROUND:-15}"
  export GUM_CONFIRM_UNSELECTED_FOREGROUND="${GUM_CONFIRM_UNSELECTED_FOREGROUND:-7}"
  export GUM_INPUT_PROMPT_FOREGROUND="${GUM_INPUT_PROMPT_FOREGROUND:-5}"
  export GUM_INPUT_CURSOR_FOREGROUND="${GUM_INPUT_CURSOR_FOREGROUND:-7}"
  export GUM_FILTER_HEADER_FOREGROUND="${GUM_FILTER_HEADER_FOREGROUND:-5}"
  export GUM_FILTER_INDICATOR_FOREGROUND="${GUM_FILTER_INDICATOR_FOREGROUND:-7}"
  export GUM_FILTER_SELECTED_INDICATOR_FOREGROUND="${GUM_FILTER_SELECTED_INDICATOR_FOREGROUND:-7}"
  export GUM_FILTER_MATCH_FOREGROUND="${GUM_FILTER_MATCH_FOREGROUND:-7}"

  local settings="$HOME/.worktree-settings"
  # shellcheck source=/dev/null
  [[ -f "$settings" ]] && source "$settings"
}

# ── Portability helpers ────────────────────────────────────────────────────────

# Portable regex capture groups: zsh uses $match[], bash uses $BASH_REMATCH[].
# After a successful [[ str =~ pattern ]], call _wt_capture N to get group N.
if [[ -n "${ZSH_VERSION:-}" ]]; then
  # shellcheck disable=SC2154  # zsh's =~ assigns $match; shellcheck checks this file as bash
  _wt_capture() { printf '%s' "${match[$1]}"; }
else
  _wt_capture() { printf '%s' "${BASH_REMATCH[$1]}"; }
fi

# ── Interactive helpers ────────────────────────────────────────────────────────

# Confirmation prompt. Returns 0=yes, 1=no, 2=abort (Esc/Ctrl-C).
_wt_confirm() {
  local prompt="$1"
  gum confirm "$prompt"
  local rc=$?

  if (( rc > 1 )); then
    return 2
  fi

  return $rc
}

# Interactive single-select menu using gum. Result stored in _WT_SELECT_RESULT; empty = cancelled.
# Usage: _wt_select_one "Header text" item1 item2 ...
_wt_select_one() {
  local header="$1"; shift
  _WT_SELECT_RESULT=$(printf '%s\n' "$@" | gum choose --header "$header") || _WT_SELECT_RESULT=""
}

# ── Settings save ─────────────────────────────────────────────────────────────

# Replaces the file with the output of the given command, which receives the file
# as its last argument. The file is unchanged when the command fails.
_wt_rewrite_file() {
  local file="$1" tmp
  shift
  tmp=$(mktemp) || return 1

  if "$@" "$file" > "$tmp" && mv -f "$tmp" "$file"; then
    return 0
  fi

  rm -f "$tmp"
  return 1
}

# Write or update a single KEY=VALUE line in ~/.worktree-settings.
_wt_save_setting() {
  local key="$1" value="$2"
  local settings="$HOME/.worktree-settings"
  if [[ -f "$settings" ]] && grep -q "^${key}=" "$settings"; then
    _wt_rewrite_file "$settings" sed "s|^${key}=.*|${key}=${value}|"
  else
    printf '%s=%s\n' "$key" "$value" >> "$settings"
  fi
}

# ── Step mode ─────────────────────────────────────────────────────────────────
# Set by --step flag. When true, _wt_step pauses after each git operation.
_WT_STEP=false

# Print what's about to happen (always), then pause if --step is active.
# Call this BEFORE the corresponding git/cd command.
# Returns 1 if the user chooses Stop (caller should propagate with || return 1).
_wt_step() {
  printf '\033[32m✓ %s\033[0m\n' "$1"
  [[ "$_WT_STEP" != true ]] && return 0
  gum confirm "Continue?" --affirmative "Continue" --negative "Stop" || { echo "Stopped." >&2; return 1; }
}

# ── Base branch ───────────────────────────────────────────────────────────────
# Set by --base <branch>. When non-empty, create cuts the worktree from this branch and
# shows no base branch menu, so a caller that cannot answer a menu can still create.
_WT_BASE=""

# ── JetBrains project ─────────────────────────────────────────────────────────
# Set by --ide-closed. When true, no command closes the project or asks for it to be closed,
# so a caller that closes the project itself, and cannot answer a prompt, can still merge.
_WT_IDE_CLOSED=false

# ── Rebase and test gate ──────────────────────────────────────────────────────
# A branch that is green on its own can be red once rebased, with no textual conflict for
# git to report: cut a branch, let another branch land on main, and the two can interact
# badly the moment they share a tree. Because the merge below is a fast-forward, the tree
# that lands is the POST-rebase tree — the one nothing tests unless we test it here. Git's
# own pre-merge-commit hook cannot cover it, since a fast-forward creates no merge commit.
#
# So both update and merge follow the same order: rebase, test, then act.

# Set by _wt_run_tests: whether a test command actually ran, as opposed to none being
# configured. Lets a summary say "skipped" instead of claiming tests passed.
_WT_TESTS_RAN=false

# Rebase a worktree's branch onto the main branch. A branch that already contains main is
# a no-op. On conflict the rebase is aborted, matching how the rest of this tool handles
# them, and the caller must not proceed.
_wt_rebase_onto_main() {
  local target_path="$1" target_branch="$2" main_branch="$3"

  _wt_step "Rebasing $target_branch onto $main_branch" || return 1

  if git -C "$target_path" rebase "$main_branch" 2>/dev/null; then
    return 0
  fi

  git -C "$target_path" rebase --abort 2>/dev/null
  echo "worktree: rebase failed due to conflicts." >&2
  echo "  Resolve conflicts manually in the worktree, then run the command again." >&2
  echo "  Worktree: $target_path" >&2
  echo "  Branch:   $target_branch" >&2
  return 1
}

# Echo the project's test command, or nothing when the project has not configured one.
# WT_TEST_CMD (environment or ~/.worktree-settings) wins; otherwise a .worktree-test file
# supplies it. Both are run as shell code, so they are trusted exactly as much as
# ~/.worktree-settings, which is sourced.
#
# The file is read from the worktree being TESTED, not from the main one: it is part of the
# tree under test, so a branch that changes how the project is tested is honoured by its own
# gate. Committing it to the base branch is what makes it present in every worktree.
_wt_test_cmd() {
  local target_path="$1"

  if [[ -n "${WT_TEST_CMD:-}" ]]; then
    printf '%s' "$WT_TEST_CMD"
    return 0
  fi

  local test_file="$target_path/.worktree-test"

  if [[ -f "$test_file" ]]; then
    printf '%s' "$(< "$test_file")"
  fi
}

# Run the project's tests in the given worktree. Returns 0 when they pass OR when the
# project configures no test command, non-zero only on a real failure — so projects that
# have not opted in behave exactly as they did before the gate existed. Sets
# _WT_TESTS_RAN so callers can tell "passed" from "never ran" in their summary.
_wt_run_tests() {
  local target_path="$1"
  local cmd
  cmd=$(_wt_test_cmd "$target_path")
  _WT_TESTS_RAN=false

  if [[ -z "$cmd" ]]; then
    printf '\033[33m• No test command configured (WT_TEST_CMD or .worktree-test) — skipping tests\033[0m\n'
    return 0
  fi

  _WT_TESTS_RAN=true
  ( cd "$target_path" && bash -c "$cmd" )
}

# ── Extra files ───────────────────────────────────────────────────────────────
# Git leaves ignored files out of a new worktree and out of a merge. A project lists the ones
# it needs in .worktree-files: create copies them into the worktree, and merge and clean copy
# the changed ones back before they remove it.
#
# create records the hash of each file it copies, so that a file is copied back only when the
# worktree changed it, and never silently over a change made in the main directory meanwhile.

# Echo each path that the worktree's .worktree-files lists, one per line.
_wt_listed_files() {
  local list="$1/.worktree-files" line

  [[ -f "$list" ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" || "$line" == "#"* ]] && continue

    if [[ "/$line/" == *"/../"* || "$line" == /* ]]; then
      echo "worktree: ignoring '$line' in .worktree-files: not a path inside the project" >&2
      continue
    fi

    printf '%s\n' "$line"
  done < "$list"
}

# Git's own folder for the worktree holds the record, so git deletes it with the worktree.
_wt_files_record() {
  local git_dir
  git_dir=$(git -C "$1" rev-parse --absolute-git-dir) || return 1
  printf '%s/worktree-files' "$git_dir"
}

_wt_file_hash() {
  git hash-object --no-filters -- "$1" 2>/dev/null
}

# Whether SQLite holds changes to the file beside it, which a copy of the file alone would lack.
_wt_has_pending_writes() {
  [[ -s "$1-journal" || -s "$1-wal" ]]
}

# Replace a file with a copy of another in one step. Fails, leaving it unchanged, when the copy
# may be incomplete.
_wt_copy_file() {
  local from="$1" to="$2" part="$2.worktree-copy"

  mkdir -p "$(dirname "$to")" || return 1

  # On macOS, -c makes a clone, which is instant, takes no space and is of a single moment.
  if ! _wt_has_pending_writes "$from" \
    && { cp -cp "$from" "$part" 2>/dev/null || cp -p "$from" "$part"; } \
    && ! _wt_has_pending_writes "$from" \
    && ! _wt_has_pending_writes "$to" \
    && mv -f "$part" "$to"; then
    return 0
  fi

  rm -f "$part"
  return 1
}

# Copy the listed files into a new worktree. A file that cannot be copied is only warned about.
_wt_copy_files_in() {
  local root="$1" target_path="$2"
  local files record file
  files=$(_wt_listed_files "$target_path")
  [[ -z "$files" ]] && return 0

  record=$(_wt_files_record "$target_path") || return 1
  _wt_step "Copying the files in .worktree-files" || return 1

  while IFS= read -r file; do
    if [[ ! -f "$root/$file" ]]; then
      echo "  Not in $root: $file"
    elif _wt_copy_file "$root/$file" "$target_path/$file"; then
      printf '%s\t%s\n' "$(_wt_file_hash "$target_path/$file")" "$file" >> "$record"
      echo "  $file"
    else
      echo "Warning: could not copy $file. If a program is writing to it, stop the program and copy it yourself." >&2
    fi
  done <<< "$files"
}

# Decide which listed files to copy back to the main directory, into _WT_FILES_BACK. Asks when
# both copies changed. Returns 1 when the worktree must stay: a file is being written, or the
# user did not choose.
_WT_FILES_BACK=()

_wt_choose_files_back() {
  local target_path="$1" main_path="$2"
  local record file recorded_hash recorded_file original ours theirs
  local -a files=() conflicts=()
  _WT_FILES_BACK=()
  record=$(_wt_files_record "$target_path") || return 1

  while IFS= read -r file; do
    [[ -n "$file" && -f "$target_path/$file" ]] && files+=("$file")
  done <<< "$(_wt_listed_files "$target_path")"

  for file in "${files[@]}"; do
    if _wt_has_pending_writes "$target_path/$file" || _wt_has_pending_writes "$main_path/$file"; then
      echo "worktree: a program is writing to $file, so the worktree is unchanged." >&2
      echo "  Stop the program, then run the command again." >&2
      return 1
    fi

    original=""

    if [[ -f "$record" ]]; then
      while IFS=$'\t' read -r recorded_hash recorded_file; do
        [[ "$recorded_file" == "$file" ]] && original="$recorded_hash"
      done < "$record"
    fi

    theirs=$(_wt_file_hash "$target_path/$file")
    [[ "$theirs" == "$original" ]] && continue

    if [[ ! -f "$main_path/$file" ]]; then
      _WT_FILES_BACK+=("$file")
      continue
    fi

    ours=$(_wt_file_hash "$main_path/$file")
    [[ "$theirs" == "$ours" ]] && continue

    if [[ "$ours" == "$original" ]]; then
      _WT_FILES_BACK+=("$file")
    else
      conflicts+=("$file")
    fi
  done

  for file in "${conflicts[@]}"; do
    _wt_select_one "$file differs in both directories. Which copy do you want to keep?" \
      "The main directory's" "The worktree's" "Cancel"

    case "$_WT_SELECT_RESULT" in
      "The worktree's") _WT_FILES_BACK+=("$file") ;;
      "The main directory's") ;;
      *)
        echo "worktree: no copy of $file was chosen, so the worktree is unchanged." >&2
        return 1
        ;;
    esac
  done
}

# Copy the files _wt_choose_files_back chose. The caller must keep the worktree when this fails.
_wt_copy_files_back() {
  local target_path="$1" main_path="$2" file

  [[ ${#_WT_FILES_BACK[@]} -eq 0 ]] && return 0
  _wt_step "Copying changed files in .worktree-files to $main_path" || return 1

  for file in "${_WT_FILES_BACK[@]}"; do
    if ! _wt_copy_file "$target_path/$file" "$main_path/$file"; then
      echo "worktree: could not copy $file to $main_path, so the worktree was not removed." >&2
      echo "  Worktree: $target_path" >&2
      return 1
    fi

    echo "  $file"
  done
}

# ── Project commands ──────────────────────────────────────────────────────────
# A project lists shell commands in .worktree-commands, in sections named for when they run:
# [before merge], [after create], or for several commands [before merge, abort, clean].

# Echo the lines of the sections of a .worktree-commands file that run at the given time for
# the given command. Returns 1, with an error, when any part of the file is malformed, so that
# a misspelled section stops the command instead of being skipped.
_wt_commands_section() {
  awk -v when="$2" -v command="$3" '
    function fail(message) {
      printf "worktree: .worktree-commands line %d: %s\n", NR, message > "/dev/stderr"
      failed = 1
      exit 1
    }

    /^\[[A-Za-z].*\][ \t]*$/ {
      header = $0
      gsub(/[][,\t]/, " ", header)
      count = split(header, words, " ")

      if (words[1] != "before" && words[1] != "after") fail("a section starts with before or after: " $0)
      if (count < 2) fail("the section names no command: " $0)

      in_section = 1
      selected = 0

      for (i = 2; i <= count; i++) {
        name = words[i] == "cleanup" ? "clean" : words[i]
        if (name !~ /^(create|update|merge|abort|clean)$/) fail("unknown command \"" words[i] "\": " $0)
        if (words[1] == when && name == command) selected = 1
      }

      next
    }

    !in_section && !/^[ \t]*(#.*)?$/ { fail("this line is in no section: " $0) }
    selected { print }
    END { if (failed) exit 1 }
  ' "$1"
}

# Read a command's sections from the .worktree-commands file of a tree into _WT_BEFORE and
# _WT_AFTER. They are held because the worktree, with its file, is gone when some of them run.
_WT_BEFORE=""
_WT_AFTER=""

_wt_load_commands() {
  local command="$1" file="$2/.worktree-commands"
  _WT_BEFORE=""
  _WT_AFTER=""
  [[ -f "$file" ]] || return 0
  _WT_BEFORE=$(_wt_commands_section "$file" before "$command") || return 1
  _WT_AFTER=$(_wt_commands_section "$file" after "$command") || return 1
}

# Run commands in the given directory, stopping at the first that fails. They are trusted shell
# code, as the test command is.
_wt_run_commands() {
  local label="$1" commands="$2" run_dir="$3" main_path="$4" target_path="$5" branch="$6"

  # Comments and blank lines alone are nothing to run.
  printf '%s\n' "$commands" | grep -qvE '^[[:space:]]*(#.*)?$' || return 0
  _wt_step "Running the project's commands $label" || return 1

  ( cd "$run_dir" \
    && WT_MAIN_DIR="$main_path" WT_WORKTREE_DIR="$target_path" WT_BRANCH="$branch" bash -ec "$commands" )
}

# Usage: _wt_run_before <command> <run dir> <main dir> <worktree dir> <branch>
_wt_run_before() {
  local command="$1"
  shift

  if ! _wt_run_commands "before $command" "$_WT_BEFORE" "$@"; then
    echo "worktree: the project's commands before $command did not finish, so $command stopped." >&2
    return 1
  fi
}

# As _wt_run_before. A failure is only warned about, because the command itself is done.
_wt_run_after() {
  local command="$1"
  shift

  if ! _wt_run_commands "after $command" "$_WT_AFTER" "$@"; then
    echo "Warning: the project's commands after $command did not finish. The $command itself is done." >&2
  fi
}

# ── Helpers ───────────────────────────────────────────────────────────────────

# Output one tab-separated line per stash: index<TAB>branch<TAB>message.
# The branch comes from the stash commit's own subject ("WIP on <branch>: …" or
# "On <branch>: …"), not from `git stash list`. That list shows the reflog message, which
# `git stash store -m` replaces, so a stash stored that way names no branch there.
_wt_stash_entries() {
  local main_path="$1"
  local log_out
  log_out=$(git -C "$main_path" log -g --format='%gd%x09%s%x09%gs' refs/stash 2>/dev/null) || return 0
  [[ -z "$log_out" ]] && return 0

  local ref subject message idx
  while IFS=$'\t' read -r ref subject message; do
    [[ "$ref" =~ ^stash@\{([0-9]+)\}$ ]] || continue
    idx="$(_wt_capture 1)"
    [[ "$subject" =~ ^(WIP\ on|On)[[:space:]]+([^:]+): ]] || continue
    printf '%s\t%s\t%s\n' "$idx" "$(_wt_capture 2)" "$message"
  done <<< "$log_out"
}

# Drop all stashes that belong to a given branch.
# Stashes are dropped from highest index to lowest to avoid index shifting.
_wt_drop_branch_stashes() {
  local branch="$1" main_path="$2"
  [[ -z "$branch" ]] && return 0

  local -a indices=()
  local idx stash_branch message
  while IFS=$'\t' read -r idx stash_branch message; do
    [[ "$stash_branch" == "$branch" ]] && indices+=("$idx")
  done <<< "$(_wt_stash_entries "$main_path")"

  [[ ${#indices[@]} -eq 0 ]] && return 0

  _wt_step "Dropping ${#indices[@]} stash(es) for branch $branch" || return 1

  # Reverse so we drop highest index first (avoids index shifting).
  local -a reversed_indices=()
  for idx in "${indices[@]}"; do
    reversed_indices=("$idx" "${reversed_indices[@]}")
  done

  for idx in "${reversed_indices[@]}"; do
    git -C "$main_path" stash drop "stash@{${idx}}" 2>/dev/null
  done
}

_wt_slugify_branch() {
  # Lowercase, spaces → hyphens, keep slashes for branch prefixes (e.g. feat/foo-bar)
  printf '%s' "$*" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9/-'
}

_wt_slugify_dir() {
  # Lowercase, spaces and slashes → hyphens, strip non-alphanumeric except hyphens
  printf '%s' "$*" | tr '[:upper:]' '[:lower:]' | tr ' /' '-' | tr -cd 'a-z0-9-'
}

_wt_project_root() {
  git rev-parse --show-toplevel 2>/dev/null
}

# If the given directory contains a .idea folder, prompt the user to close the
# JetBrains project before proceeding (so the IDE doesn't lock files during
# worktree removal).
_wt_check_jetbrains() {
  local dir="$1"
  [[ "$_WT_IDE_CLOSED" == true ]] && return 0

  if [[ -d "$dir/.idea" ]]; then
    local display_path="${dir/#$HOME/~}"
    gum confirm "Please close the JetBrains project at ${display_path}." \
      --affirmative "Done" --negative "Skip" || true
  fi
}

# Close the JetBrains project of a worktree with the project's own
# scripts/close-ide-project.sh, or ask the user to close it when the project has no such
# script. Returns 1 when the script fails, because the project is then possibly still open.
_wt_close_jetbrains() {
  local dir="$1"
  local script="./scripts/close-ide-project.sh"

  if [[ ! -x "$dir/$script" ]]; then
    _wt_check_jetbrains "$dir"
    return 0
  fi

  # The script opens a project that is not open, so do not run it for a directory that was
  # never opened in the IDE.
  if [[ "$_WT_IDE_CLOSED" == true || ! -d "$dir/.idea" ]]; then
    return 0
  fi

  _wt_step "Closing the JetBrains project at $dir" || return 1

  if ! ( cd "$dir" && "$script" . ); then
    echo "worktree: could not close the JetBrains project, so the worktree is unchanged." >&2
    echo "  Close it yourself, then run the command again with --ide-closed." >&2
    return 1
  fi
}

# Return 1, with an error, when a worktree has uncommitted changes or untracked files.
_wt_require_clean() {
  local target_path="$1" target_branch="$2"

  if [[ -n "$(git -C "$target_path" status --porcelain 2>/dev/null)" ]]; then
    echo "worktree: the worktree has uncommitted changes or untracked files" >&2
    echo "  Worktree: $target_path" >&2
    echo "  Branch:   $target_branch" >&2
    echo "  Commit, stash, or remove them, then run the command again." >&2
    return 1
  fi
}

# Output one tab-separated line per worktree: path<TAB>locked<TAB>head<TAB>branch
# 'branch' has refs/heads/ stripped; empty string if detached HEAD.
# Fields that can be empty must stay last: tab is IFS whitespace, so `read` collapses
# consecutive tabs and an empty field in the middle shifts every later field left.
_wt_worktree_data() {
  # Capture git output first to avoid process substitution issues in zsh.
  # Also avoids clobbering zsh's special $path array (tied to $PATH).
  local git_out
  git_out=$(git worktree list --porcelain 2>/dev/null) || return 1
  [[ -z "$git_out" ]] && return 1

  local cur_path="" branch="" head="" locked="0" line
  while IFS= read -r line; do
    case "$line" in
      "worktree "*)
        if [[ -n "$cur_path" ]]; then
          printf '%s\t%s\t%s\t%s\n' "$cur_path" "$locked" "$head" "$branch"
        fi
        cur_path="${line#worktree }"
        branch="" head="" locked="0"
        ;;
      "HEAD "*)
        head="${line#HEAD }"
        ;;
      "branch "*)
        branch="${line#branch refs/heads/}"
        ;;
      locked|"locked "*)
        locked="1"
        ;;
    esac
  done <<< "$git_out"
  if [[ -n "$cur_path" ]]; then
    printf '%s\t%s\t%s\t%s\n' "$cur_path" "$locked" "$head" "$branch"
  fi
}

# Detect target worktree for merge/abort commands.
# If CWD is a non-main worktree → auto-selects it.
# If CWD is main → presents a numbered menu.
# Sets (in calling scope via dynamic scoping):
#   _wt_target_path, _wt_target_branch, _wt_main_path, _wt_main_branch
# Returns 1 on error, 0 on success (including user cancellation via empty _wt_target_path).
_wt_detect_context() {
  local verb="${1:-operation}"
  local wt_data
  wt_data=$(_wt_worktree_data)
  if [[ -z "$wt_data" ]]; then
    echo "worktree: not inside a git repository" >&2
    return 1
  fi

  _wt_main_path=$(printf '%s\n' "$wt_data" | head -1 | cut -f1)
  _wt_main_branch=$(printf '%s\n' "$wt_data" | head -1 | cut -f4)

  local current_root
  current_root=$(_wt_project_root)

  if [[ "$current_root" != "$_wt_main_path" ]]; then
    # Inside a non-main worktree — auto-select it
    _wt_target_path="$current_root"
    _wt_target_branch=$(printf '%s\n' "$wt_data" | while IFS=$'\t' read -r p _ _ b; do
      if [[ "$p" == "$current_root" ]]; then printf '%s' "$b"; break; fi
    done)
  else
    # In main — build list of non-main worktrees for user to choose from
    local non_main="" p b line
    while IFS=$'\t' read -r p _ _ b; do
      [[ "$p" == "$_wt_main_path" ]] && continue
      non_main+="${b} — ${p}"$'\n'
    done <<< "$wt_data"
    non_main="${non_main%$'\n'}"  # strip trailing newline

    if [[ -z "$non_main" ]]; then
      echo "worktree: no worktrees found to $verb" >&2
      return 1
    fi

    local -a non_main_arr=()
    while IFS= read -r line; do
      [[ -n "$line" ]] && non_main_arr+=("$line")
    done <<< "$non_main"

    _wt_select_one "Select worktree to $verb:" "${non_main_arr[@]}"
    local choice="$_WT_SELECT_RESULT"
    if [[ -z "$choice" ]]; then
      _wt_target_path=""
      return 0
    fi

    # Parse "branch — path" — uses % (shortest suffix) and ## (longest prefix)
    _wt_target_branch="${choice% — *}"
    _wt_target_path="${choice##* — }"
  fi
}

# ── MCP server copy ───────────────────────────────────────────────────────────

_wt_copy_mcp_servers() {
  _wt_ensure_dependencies || return 1

  local project_dir="$1" worktree_path="$2"
  shift 2
  local selected_servers=("$@")
  local claude_json="$HOME/.claude.json"

  local source_count
  source_count=$(jq --arg project "$project_dir" \
    '.projects[$project].mcpServers // {} | length' "$claude_json")
  if [[ "$source_count" == "0" ]]; then
    echo "No MCP servers found for project: $project_dir" >&2
    return 1
  fi

  local server_names
  server_names=$(printf '%s\n' "${selected_servers[@]}" | jq -R . | jq -s .)

  local servers_to_copy
  servers_to_copy=$(jq --arg project "$project_dir" --argjson names "$server_names" \
    '.projects[$project].mcpServers | with_entries(select([.key] | inside($names)))' \
    "$claude_json")
  if [[ "$servers_to_copy" == "{}" ]]; then
    echo "No matching servers found" >&2
    return 1
  fi

  _wt_rewrite_file "$claude_json" jq --arg worktree "$worktree_path" --argjson servers "$servers_to_copy" '
    if .projects[$worktree] == null then
      .projects[$worktree] = {
        allowedTools: [],
        mcpContextUris: [],
        mcpServers: {},
        enabledMcpjsonServers: [],
        disabledMcpjsonServers: [],
        hasTrustDialogAccepted: false,
        projectOnboardingSeenCount: 0,
        hasClaudeMdExternalIncludesApproved: false,
        hasClaudeMdExternalIncludesWarningShown: false
      }
    end |
    .projects[$worktree].mcpServers += $servers
  ' || return 1

  local copied
  copied=$(jq -r 'keys | join(", ")' <<< "$servers_to_copy")
  echo "Copied MCP servers: $copied"
}

_wt_copy_trust() {
  _wt_rewrite_file "$HOME/.claude.json" jq --arg root "$1" --arg wt "$2" '
    if .projects[$root].hasTrustDialogAccepted == true
    then .projects[$wt].hasTrustDialogAccepted = true
    else . end'
}

# ── Command: create ───────────────────────────────────────────────────────────

_wt_cmd_create() {
  local name="$*"

  # Prompt for name if not given
  if [[ -z "$name" ]]; then
    name=$(gum input --placeholder "Worktree name") || return 0
    [[ -z "$name" ]] && return 0
  fi

  # Derive paths
  local root
  root=$(_wt_project_root)
  if [[ -z "$root" ]]; then
    echo "worktree: not inside a git repository" >&2
    return 1
  fi
  if [[ -n "$_WT_BASE" ]] && ! git -C "$root" rev-parse --verify "refs/heads/$_WT_BASE" &>/dev/null; then
    echo "worktree: base branch '$_WT_BASE' does not exist" >&2
    return 1
  fi
  local project_name
  project_name=$(basename "$root")
  local branch
  branch=$(_wt_slugify_branch "$name")
  local dir_slug
  dir_slug=$(_wt_slugify_dir "$name")
  local worktree_dir
  worktree_dir="$(cd "$root/.." 2>/dev/null && pwd)/${project_name}-worktrees"
  local worktree_path="${worktree_dir}/${dir_slug}"

  # Check uniqueness against existing worktrees
  local existing_worktrees wt_path wt_branch
  existing_worktrees=$(_wt_worktree_data)
  while IFS=$'\t' read -r wt_path _ _ wt_branch; do
    [[ "$wt_path" == "$root" ]] && continue  # skip main worktree
    local existing_name="${wt_path##*/}"
    if [[ "$existing_name" == "$dir_slug" ]] || [[ "$wt_branch" == "$branch" ]]; then
      echo "worktree: name '$name' is already in use (worktree: $wt_path, branch: $wt_branch)" >&2
      return 1
    fi
  done <<< "$existing_worktrees"

  # If branch already exists, ask to overwrite
  if git -C "$root" rev-parse --verify "refs/heads/$branch" &>/dev/null; then
    if ! _wt_confirm "Branch '$branch' already exists. Overwrite it?"; then
      return 0
    fi
    git -C "$root" branch -D "$branch"
  fi

  # Check if worktree directory already exists
  if [[ -d "$worktree_path" ]]; then
    if ! _wt_confirm "Directory '${worktree_path##*/}' already exists. Overwrite it?"; then
      return 0
    fi
    _wt_check_jetbrains "$worktree_path"
    rm -rf "$worktree_path"
  fi

  _wt_load_commands create "$root" || return 1
  _wt_run_before create "$root" "$root" "$worktree_path" "$branch" || return 1

  # Check for uncommitted changes
  local copy_changes=false
  if [[ -n "$(git -C "$root" status --porcelain 2>/dev/null)" ]]; then
    _wt_select_one "There are untracked/uncommitted changes. Copy them to the worktree?" \
      "Yes" "No" "Cancel"
    local changes_action="$_WT_SELECT_RESULT"
    case "$changes_action" in
      "Yes")
        copy_changes=true
        _wt_step "Stashing uncommitted changes (will restore immediately)" || return 1
        git -C "$root" stash --include-untracked
        git -C "$root" stash apply
        ;;
      "No")
        : # proceed without stashing
        ;;
      *)
        return 0  # Cancel
        ;;
    esac
  fi

  # Create worktree directory if needed
  mkdir -p "$worktree_dir"

  # Select base branch
  local branch_list
  branch_list=$(git -C "$root" branch | sed 's/^[* ]*//')
  local num_branches=0
  while IFS= read -r _; do (( num_branches++ )) || true; done <<< "$branch_list"

  local base_branch="" b
  if [[ -n "$_WT_BASE" ]]; then
    base_branch="$_WT_BASE"
    echo "Using base branch: $base_branch"
  elif [[ "$num_branches" -eq 1 ]]; then
    base_branch=$(printf '%s\n' "$branch_list" | tr -d ' ')
    echo "Using base branch: $base_branch"
  else
    local -a branch_arr=()
    while IFS= read -r b; do
      b=$(printf '%s' "$b" | tr -d ' ')
      [[ -n "$b" ]] && branch_arr+=("$b")
    done <<< "$branch_list"

    # Put 'develop' first so it is the default selection
    local -a ordered_arr=()
    for b in "${branch_arr[@]}"; do
      [[ "$b" == "develop" ]] && ordered_arr=("develop" "${ordered_arr[@]}")
      [[ "$b" != "develop" ]] && ordered_arr+=("$b")
    done

    _wt_select_one "Select base branch:" "${ordered_arr[@]}"
    base_branch="$_WT_SELECT_RESULT"
    [[ -z "$base_branch" ]] && { [[ "$copy_changes" == true ]] && git -C "$root" stash drop; return 0; }
  fi

  # Create the worktree
  _wt_step "Creating worktree '$branch' based on $base_branch" || {
    [[ "$copy_changes" == true ]] && git -C "$root" stash drop
    return 1
  }
  if ! git -C "$root" worktree add -b "$branch" "$worktree_path" "$base_branch"; then
    [[ "$copy_changes" == true ]] && git -C "$root" stash drop
    echo "worktree: failed to create worktree" >&2
    return 1
  fi

  # Apply stash into new worktree
  if [[ "$copy_changes" == true ]]; then
    _wt_step "Applying stash to new worktree" || return 1
    if ! git -C "$worktree_path" stash pop; then
      echo "Warning: Could not apply changes to the worktree. Your stash is preserved." >&2
      echo "  To apply manually: cd $worktree_path && git stash pop" >&2
      echo "  To drop the stash:  git stash drop" >&2
    fi
  fi

  _wt_copy_files_in "$root" "$worktree_path" || return 1

  _wt_copy_trust "$root" "$worktree_path" || echo "Warning: could not copy folder trust." >&2

  # Copy MCP servers
  local mcp_copy_succeeded=false
  local serena_copied=false
  local srv_name srv s
  if [[ -f "$HOME/.claude.json" ]]; then
    _wt_ensure_dependencies || return 1
    local mcp_json
    mcp_json=$(jq --arg project "$root" '.projects[$project].mcpServers // {}' \
      "$HOME/.claude.json" 2>/dev/null)

    if [[ -n "$mcp_json" && "$mcp_json" != "{}" ]]; then
      local always_copy=()
      local optional=()
      while IFS= read -r srv_name; do
        [[ -z "$srv_name" ]] && continue
        if [[ "$srv_name" == "serena" ]]; then
          always_copy+=("$srv_name")
        else
          optional+=("$srv_name")
        fi
      done <<< "$(jq -r 'keys[]' <<< "$mcp_json")"

      local selected=("${always_copy[@]}")
      if [[ ${#optional[@]} -gt 0 ]]; then
        local chosen_str
        chosen_str=$(printf '%s\n' "${optional[@]}" | \
          gum choose --no-limit --header "Select MCP servers to copy to the new worktree") || chosen_str=""
        while IFS= read -r srv; do
          [[ -n "$srv" ]] && selected+=("$srv")
        done <<< "$chosen_str"
      fi

      if [[ ${#selected[@]} -gt 0 ]]; then
        if _wt_copy_mcp_servers "$root" "$worktree_path" "${selected[@]}"; then
          mcp_copy_succeeded=true
          for s in "${selected[@]}"; do
            [[ "$s" == "serena" ]] && serena_copied=true
          done
        else
          echo "Warning: Failed to copy MCP servers." >&2
        fi
      fi
    fi
  fi

  # Open in JetBrains IDE if .idea/ exists
  if [[ -d "$root/.idea" ]]; then
    local open_ide=false
    if [[ "$serena_copied" == true && "$mcp_copy_succeeded" == true ]]; then
      open_ide=true
    elif [[ "${OPEN_JETBRAINS_IDE:-}" == "true" ]]; then
      open_ide=true
    elif [[ "${OPEN_JETBRAINS_IDE:-}" != "false" ]]; then
      echo ""
      if _wt_confirm "Open worktree in JetBrains IDE?"; then
        open_ide=true
      fi
      if _wt_confirm "Save this choice as a preference?"; then
        _wt_save_setting "OPEN_JETBRAINS_IDE" "$open_ide"
      fi
    fi
    if [[ "$open_ide" == true ]]; then
      idea "$worktree_path" 2>/dev/null || echo "Warning: 'idea' command not found; open manually." >&2
    fi
  fi

  # cd into new worktree
  _wt_step "Switching to new worktree ($worktree_path)" || return 1
  cd "$worktree_path" || return 1

  echo ""
  echo "Worktree created:"
  echo "  Path:     $worktree_path"
  echo "  Branch:   $branch"
  echo "  Based on: $base_branch"

  _wt_load_commands create "$worktree_path" || return 1
  _wt_run_after create "$worktree_path" "$root" "$worktree_path" "$branch"
}

# ── Command: merge ────────────────────────────────────────────────────────────

_wt_cmd_merge() {
  local _wt_target_path="" _wt_target_branch="" _wt_main_path="" _wt_main_branch=""
  _wt_detect_context "merge" || return $?
  [[ -z "$_wt_target_path" ]] && return 0  # user cancelled

  local target_path="$_wt_target_path"
  local target_branch="$_wt_target_branch"
  local main_path="$_wt_main_path"
  local main_branch="$_wt_main_branch"

  if [[ -z "$target_branch" ]]; then
    echo "worktree: cannot merge a worktree in detached HEAD state" >&2
    return 1
  fi

  _wt_require_clean "$target_path" "$target_branch" || return 1

  # Verify main branch is checked out in main directory
  local current_main_branch
  current_main_branch=$(git -C "$main_path" branch --show-current 2>/dev/null)
  if [[ "$current_main_branch" != "$main_branch" ]]; then
    echo "worktree: main directory is not on the expected branch" >&2
    echo "  Expected: $main_branch" >&2
    echo "  Actual:   $current_main_branch" >&2
    echo "  Please check out '$main_branch' and try again." >&2
    return 1
  fi

  _wt_load_commands merge "$target_path" || return 1
  _wt_run_before merge "$target_path" "$main_path" "$target_path" "$target_branch" || return 1
  _wt_close_jetbrains "$target_path" || return 1

  # The IDE, or the commands above, can write files, and the forced removal below would
  # delete them.
  _wt_require_clean "$target_path" "$target_branch" || return 1

  _wt_choose_files_back "$target_path" "$main_path" || return 1

  # Rebase unconditionally (a no-op when the branch already contains main) so the tests
  # below run on the exact tree the fast-forward will put on main. See the test gate.
  _wt_rebase_onto_main "$target_path" "$target_branch" "$main_branch" || return 1
  _wt_step "Testing the rebased tree in $target_path" || return 1

  if ! _wt_run_tests "$target_path"; then
    echo "" >&2
    echo "worktree: tests FAILED on the rebased tree — nothing was merged." >&2
    echo "  The rebase stands, so fix the failures in the worktree, commit, and run" >&2
    echo "  merge again. The worktree and branch are left intact." >&2
    echo "  Worktree: $target_path" >&2
    echo "  Branch:   $target_branch" >&2
    return 1
  fi

  _wt_step "Fast-forward merging $target_branch into $main_branch" || return 1

  if ! git -C "$main_path" merge --ff-only "$target_branch"; then
    echo "worktree: fast-forward merge failed even though the rebase was clean." >&2
    echo "  Nothing was merged; $main_branch may have moved during this run." >&2
    echo "  Worktree: $target_path" >&2
    echo "  Branch:   $target_branch" >&2
    return 1
  fi

  _wt_copy_files_back "$target_path" "$main_path" || return 1

  # Cleanup: remove worktree files
  _wt_step "Removing worktree directory $target_path" || return 1
  git worktree remove --force "$target_path" 2>/dev/null
  rm -rf "$target_path" 2>/dev/null

  if [[ -d "$target_path" ]]; then
    echo "Warning: Could not remove $target_path — please delete it manually." >&2
  fi

  _wt_drop_branch_stashes "$target_branch" "$main_path" || return 1

  # Delete the branch
  _wt_step "Deleting branch $target_branch" || return 1
  git -C "$main_path" branch -d "$target_branch" 2>/dev/null

  # cd back to main project directory
  _wt_step "Switching to main directory ($main_path)" || return 1
  cd "$main_path" || return 1

  echo ""
  echo "Worktree merged successfully:"
  echo "  Merged:         $target_branch → $main_branch"
  echo "  Removed:        $target_path"
  echo "  Deleted branch: $target_branch"

  _wt_run_after merge "$main_path" "$main_path" "$target_path" "$target_branch"
}

# ── Command: update ───────────────────────────────────────────────────────────

# Bring a worktree's branch up to date with main mid-development: the same rebase and test
# gate merge uses, minus the merge. Running this whenever main moves means a bad interaction
# surfaces while its cause is still one rebase, instead of days later under a pile of work.
_wt_cmd_update() {
  local _wt_target_path="" _wt_target_branch="" _wt_main_path="" _wt_main_branch=""
  _wt_detect_context "update" || return $?
  [[ -z "$_wt_target_path" ]] && return 0  # user cancelled

  local target_path="$_wt_target_path"
  local target_branch="$_wt_target_branch"
  local main_path="$_wt_main_path"
  local main_branch="$_wt_main_branch"

  if [[ -z "$target_branch" ]]; then
    echo "worktree: cannot update a worktree in detached HEAD state" >&2
    return 1
  fi

  _wt_require_clean "$target_path" "$target_branch" || return 1

  _wt_load_commands update "$target_path" || return 1
  _wt_run_before update "$target_path" "$main_path" "$target_path" "$target_branch" || return 1

  _wt_rebase_onto_main "$target_path" "$target_branch" "$main_branch" || return 1
  _wt_step "Testing the rebased tree in $target_path" || return 1

  if ! _wt_run_tests "$target_path"; then
    echo "" >&2
    echo "worktree: tests FAILED after rebasing onto $main_branch." >&2
    echo "  The rebase stands, so fix the failures in the worktree and commit." >&2
    echo "  Worktree: $target_path" >&2
    echo "  Branch:   $target_branch" >&2
    return 1
  fi

  echo ""
  echo "Worktree updated successfully:"
  echo "  Rebased: $target_branch onto $main_branch"

  if [[ "$_WT_TESTS_RAN" == true ]]; then
    echo "  Tests:   passed"
  else
    echo "  Tests:   skipped (no test command configured)"
  fi

  echo "  Not merged — use 'worktree merge' when the branch is done."

  _wt_run_after update "$target_path" "$main_path" "$target_path" "$target_branch"
}

# ── Command: abort ────────────────────────────────────────────────────────────

_wt_cmd_abort() {
  local _wt_target_path="" _wt_target_branch="" _wt_main_path="" _wt_main_branch=""
  _wt_detect_context "abort" || return $?
  [[ -z "$_wt_target_path" ]] && return 0  # user cancelled

  local target_path="$_wt_target_path"
  local target_branch="$_wt_target_branch"
  local main_path="$_wt_main_path"

  local branch_display="${target_branch:-<detached HEAD>}"
  if ! _wt_confirm "Permanently delete worktree and branch '$branch_display'?"; then
    return 0
  fi

  _wt_load_commands abort "$target_path" || return 1
  _wt_run_before abort "$target_path" "$main_path" "$target_path" "$target_branch" || return 1
  _wt_close_jetbrains "$target_path" || return 1

  # Remove worktree (try without --force first, then with)
  _wt_step "Removing worktree directory $target_path" || return 1
  if ! git worktree remove "$target_path" 2>/dev/null; then
    if ! git worktree remove --force "$target_path" 2>/dev/null; then
      echo "worktree: failed to remove worktree '$target_path'" >&2
      return 1
    fi
  fi

  # Force-delete branch and its stashes (skip for detached HEAD)
  if [[ -n "$target_branch" ]]; then
    _wt_drop_branch_stashes "$target_branch" "$main_path" || return 1
    _wt_step "Deleting branch $target_branch" || return 1
    git -C "$main_path" branch -D "$target_branch" 2>/dev/null
  fi

  # cd back to main project directory
  _wt_step "Switching to main directory ($main_path)" || return 1
  cd "$main_path" || return 1

  echo ""
  echo "Worktree aborted:"
  echo "  Removed:        $target_path"
  [[ -n "$target_branch" ]] && echo "  Deleted branch: $target_branch"

  _wt_run_after abort "$main_path" "$main_path" "$target_path" "$target_branch"
}

# ── Command: list ─────────────────────────────────────────────────────────────

_wt_cmd_list() {
  local wt_data wt_path branch head locked
  local current_root marker label branch_display
  local i=0

  wt_data=$(_wt_worktree_data)
  if [[ -z "$wt_data" ]]; then
    echo "worktree: not inside a git repository" >&2
    return 1
  fi

  # Check if only one worktree (the main): no embedded newline means single entry
  if [[ "$wt_data" != *$'\n'* ]]; then
    echo "No worktrees found. Use 'worktree create' to create one."
    return 0
  fi

  current_root=$(_wt_project_root)

  printf '\033[4mGit worktrees\033[0m\n'

  while IFS=$'\t' read -r wt_path locked head branch; do
    marker=" "
    [[ "$wt_path" == "$current_root" ]] && marker="*"

    if [[ $i -eq 0 ]]; then
      label="[main]"
      # Main: show tilde-shortened full path + branch
      local display_path="${wt_path/#$HOME/~}"
      if [[ -n "$branch" ]]; then
        branch_display=" ($branch)"
      else
        branch_display=" (${head:0:7})"
      fi
      [[ "$locked" == "1" ]] && branch_display+=" [locked]"
      printf '%s%s %s%s\n' "$marker" "$label" "$display_path" "$branch_display"
    else
      label="[work]"
      # Work: show only the worktree directory name
      local display_name="${wt_path##*/}"
      [[ "$locked" == "1" ]] && display_name+=" [locked]"
      printf '%s%s %s\n' "$marker" "$label" "$display_name"
    fi
    (( i++ )) || true
  done <<< "$wt_data"
}

# ── Command: switch ───────────────────────────────────────────────────────────

_wt_cmd_switch() {
  local partial="${1:-}"
  local wt_data
  wt_data=$(_wt_worktree_data)
  if [[ -z "$wt_data" ]]; then
    echo "worktree: not inside a git repository" >&2
    return 1
  fi

  local current_root
  current_root=$(_wt_project_root)

  # Build list of non-current worktrees as "branch — path" lines
  local candidates="" wt_path branch head
  while IFS=$'\t' read -r wt_path _ head branch; do
    [[ "$wt_path" == "$current_root" ]] && continue
    local display_branch="${branch:-${head:0:7}}"
    candidates+="${display_branch} — ${wt_path}"$'\n'
  done <<< "$wt_data"
  candidates="${candidates%$'\n'}"

  if [[ -z "$candidates" ]]; then
    echo "No other worktrees found. Use 'worktree create' to create one."
    return 0
  fi

  local target=""
  if [[ -n "$partial" ]]; then
    # Filter by partial name (case-insensitive)
    local matched
    matched=$(printf '%s\n' "$candidates" | grep -i "$partial" || true)
    local match_count=0
    [[ -n "$matched" ]] && match_count=$(printf '%s\n' "$matched" | grep -c . || echo 0)

    if [[ "$match_count" -eq 1 ]]; then
      target="$matched"
    elif [[ "$match_count" -eq 0 ]]; then
      echo "No worktree matching '$partial' found. Showing all worktrees." >&2
    else
      candidates="$matched"
    fi
  fi

  if [[ -z "$target" ]]; then
    local -a candidates_arr=()
    local line
    while IFS= read -r line; do
      [[ -n "$line" ]] && candidates_arr+=("$line")
    done <<< "$candidates"
    _wt_select_one "Select worktree to switch to:" "${candidates_arr[@]}"
    target="$_WT_SELECT_RESULT"
    [[ -z "$target" ]] && return 0
  fi

  local target_branch="${target% — *}"
  local target_path="${target##* — }"

  cd "$target_path" || return 1
  echo "Switched to worktree:"
  echo "  Path:   $target_path"
  echo "  Branch: $target_branch"
}

# ── Command: cleanup ──────────────────────────────────────────────────────────

# Echo a one-line warning when a commit has history that is not in the main branch, or when
# that cannot be determined; echo nothing when the main branch contains all of it.
_wt_unmerged_warning() {
  local main_path="$1" main_branch="$2" head="$3"
  local base="${main_branch:-HEAD}" count
  if ! count=$(git -C "$main_path" rev-list --count "${base}..${head}" 2>/dev/null); then
    printf 'WARNING: could not check for commits missing from %s.' "$base"
  elif [[ "$count" -gt 0 ]]; then
    printf 'WARNING: this worktree has %s commit(s) that are not in %s.' "$count" "$base"
  fi
}

_wt_cmd_clean() {
  local root
  root=$(_wt_project_root)
  if [[ -z "$root" ]]; then
    echo "worktree: not inside a git repository" >&2
    return 1
  fi

  local wt_data
  wt_data=$(_wt_worktree_data)
  if [[ -z "$wt_data" ]]; then
    echo "worktree: not inside a git repository" >&2
    return 1
  fi

  local main_path main_branch
  main_path=$(printf '%s\n' "$wt_data" | head -1 | cut -f1)
  main_branch=$(printf '%s\n' "$wt_data" | head -1 | cut -f4)

  local current_root
  current_root=$(_wt_project_root)

  local found_issues=false

  # ── 1. Stale git worktree registrations (directory missing) ─────────────────
  # A locked worktree is not stale: git's lock marks one whose directory is expected to be
  # missing at times, such as on an unmounted drive.
  local -a stale_entries=()
  local wt_path branch head locked entry reg dir
  while IFS=$'\t' read -r wt_path locked head branch; do
    [[ "$wt_path" == "$main_path" ]] && continue
    [[ "$locked" == "1" || -d "$wt_path" ]] && continue
    stale_entries+=("${wt_path}	${head}	${branch}")
  done <<< "$wt_data"

  if [[ ${#stale_entries[@]} -gt 0 ]]; then
    found_issues=true
    echo "Stale worktree registrations (directory no longer exists):"
    for entry in "${stale_entries[@]}"; do
      IFS=$'\t' read -r wt_path head branch <<< "$entry"
      echo "  ${branch:-<detached>}  ($wt_path)"
    done

    local question warning rc
    for entry in "${stale_entries[@]}"; do
      IFS=$'\t' read -r wt_path head branch <<< "$entry"
      if [[ -n "$branch" ]]; then
        question="Remove stale worktree '${wt_path##*/}' and delete branch '$branch' and its stashes?"
      else
        question="Remove stale worktree '${wt_path##*/}' (detached HEAD)?"
      fi
      warning=$(_wt_unmerged_warning "$main_path" "$main_branch" "$head")
      [[ -n "$warning" ]] && question="${warning}"$'\n'"${question}"

      echo ""
      _wt_confirm "$question"
      rc=$?
      (( rc == 2 )) && break
      (( rc == 0 )) || continue

      _wt_step "Removing stale registration $wt_path" || return 1
      if ! git -C "$main_path" worktree remove --force "$wt_path"; then
        echo "worktree: failed to remove registration '$wt_path'; its branch was kept." >&2
        continue
      fi
      if [[ -n "$branch" ]]; then
        _wt_drop_branch_stashes "$branch" "$main_path" || return 1
        _wt_step "Deleting branch $branch" || return 1
        git -C "$main_path" branch -D "$branch"
      fi
    done
    echo ""
  fi

  # ── 2. Registered worktrees with branches merged into main ──────────────────
  local -a merged_entries=()
  local branch_head main_head
  while IFS=$'\t' read -r wt_path locked _ branch; do
    [[ "$wt_path" == "$main_path" ]] && continue
    [[ "$locked" == "1" || ! -d "$wt_path" ]] && continue
    [[ -z "$branch" ]] && continue  # skip detached HEAD
    # A branch is "merged" only if it's an ancestor of main AND has diverged
    # (i.e., has commits beyond the merge-base). A branch at the same commit
    # as main simply hasn't started work yet.
    if git -C "$main_path" merge-base --is-ancestor "$branch" "$main_branch" 2>/dev/null; then
      branch_head=$(git -C "$main_path" rev-parse "$branch" 2>/dev/null)
      main_head=$(git -C "$main_path" rev-parse "$main_branch" 2>/dev/null)
      [[ "$branch_head" == "$main_head" ]] && continue
      merged_entries+=("${branch}	${wt_path}")
    fi
  done <<< "$wt_data"

  if [[ ${#merged_entries[@]} -gt 0 ]]; then
    found_issues=true
    echo "Worktrees whose branches are already merged into '$main_branch':"
    for entry in "${merged_entries[@]}"; do
      local b="${entry%%	*}" p="${entry##*	}"
      echo "  $b  ($p)"
    done
    echo ""
    for entry in "${merged_entries[@]}"; do
      local branch="${entry%%	*}" wt_path="${entry##*	}"
      echo ""
      _wt_require_clean "$wt_path" "$branch" || continue
      _wt_confirm "Remove worktree and delete branch '$branch'?"
      local rc=$?
      (( rc == 2 )) && break

      if (( rc == 0 )); then
        _wt_load_commands clean "$wt_path" || continue
        _wt_run_before clean "$wt_path" "$main_path" "$wt_path" "$branch" || continue
        _wt_close_jetbrains "$wt_path" || return 1

        # The IDE, or the commands above, can write files, and the forced removal below
        # would delete them.
        _wt_require_clean "$wt_path" "$branch" || continue

        _wt_choose_files_back "$wt_path" "$main_path" || continue
        _wt_copy_files_back "$wt_path" "$main_path" || continue

        _wt_drop_branch_stashes "$branch" "$main_path" || return 1
        _wt_step "Removing worktree directory $wt_path" || return 1
        git -C "$main_path" worktree remove --force "$wt_path" 2>/dev/null
        rm -rf "$wt_path" 2>/dev/null
        _wt_step "Deleting branch $branch" || return 1
        git -C "$main_path" branch -d "$branch" 2>/dev/null
        echo "Removed: $wt_path, deleted branch: $branch"
        echo ""

        if [[ "$wt_path" == "$current_root" ]]; then
          _wt_step "Switching to main directory ($main_path)" || return 1
          cd "$main_path" || return 1
        fi

        _wt_run_after clean "$main_path" "$main_path" "$wt_path" "$branch"
      fi
    done
  fi

  # ── 3. Orphaned directories (not registered with git) ───────────────────────
  local project_name
  project_name=$(basename "$main_path")
  local worktree_base
  worktree_base="$(cd "$main_path/.." 2>/dev/null && pwd)/${project_name}-worktrees"

  if [[ -d "$worktree_base" ]]; then
    # Collect registered worktree paths (excluding main)
    local -a registered_paths=()
    while IFS=$'\t' read -r wt_path _ _ _; do
      [[ "$wt_path" == "$main_path" ]] && continue
      registered_paths+=("$wt_path")
    done <<< "$wt_data"

    local -a orphans=()
    while IFS= read -r dir; do
      [[ -z "$dir" ]] && continue
      local is_registered=false
      for reg in "${registered_paths[@]}"; do
        [[ "$dir" == "$reg" ]] && is_registered=true && break
      done
      [[ "$is_registered" == false ]] && orphans+=("$dir")
    done < <(find "$worktree_base" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)

    if [[ ${#orphans[@]} -gt 0 ]]; then
      found_issues=true
      echo "Orphaned directories in worktree base (not registered with git):"
      for dir in "${orphans[@]}"; do
        echo "  ${dir##*/}  ($dir)"
      done
      echo ""
      for dir in "${orphans[@]}"; do
        echo ""
        _wt_confirm "Remove orphaned directory '${dir##*/}'?"
        local rc=$?
        (( rc == 2 )) && break

        if (( rc == 0 )); then
          _wt_check_jetbrains "$dir"
          rm -rf "$dir" 2>/dev/null
          echo "Removed: $dir"
        fi
      done
      echo ""
    fi
  fi

  # ── 4. Stashes for branches that no longer exist ────────────────────────────
  local stash_entries
  stash_entries=$(_wt_stash_entries "$main_path")

  if [[ -n "$stash_entries" ]]; then
    # Map branch name → list of "stash@{N}: <message>" entries for dead branches
    local -a orphaned_stashes=()
    local idx stash_branch message
    while IFS=$'\t' read -r idx stash_branch message; do
      if ! git -C "$main_path" rev-parse --verify "refs/heads/${stash_branch}" &>/dev/null; then
        orphaned_stashes+=("${idx}	${stash_branch}	stash@{${idx}}: ${message}")
      fi
    done <<< "$stash_entries"

    if [[ ${#orphaned_stashes[@]} -gt 0 ]]; then
      found_issues=true
      echo "Stashes for branches that no longer exist:"
      local rest msg
      for entry in "${orphaned_stashes[@]}"; do
        rest="${entry#*	}"
        msg="${rest#*	}"
        echo "  $msg"
      done
      echo ""

      # Reverse so we process highest stash index first (avoids index shifting on drop).
      # Uses array iteration instead of C-style indexing for zsh compatibility (1-indexed).
      local -a reversed_stashes=()
      for entry in "${orphaned_stashes[@]}"; do
        reversed_stashes=("$entry" "${reversed_stashes[@]}")
      done

      for entry in "${reversed_stashes[@]}"; do
        idx="${entry%%	*}"
        rest="${entry#*	}"
        stash_branch="${rest%%	*}"
        msg="${rest#*	}"
        echo ""
        _wt_confirm "Delete stash for gone branch '$stash_branch': ${msg}?"
        local rc=$?
        (( rc == 2 )) && break

        if (( rc == 0 )); then
          git -C "$main_path" stash drop "stash@{${idx}}"
          echo "Dropped stash@{${idx}}"
        fi
      done

      echo ""
    fi
  fi

  if [[ "$found_issues" == false ]]; then
    echo "No worktree issues found. Everything looks clean."
    echo ""
  fi
}

# ── Command: help ─────────────────────────────────────────────────────────────

_wt_cmd_help() {
  cat <<'END_OF_HELP'
Worktree Commands
═══════════════════════════════════════════════════════════

CREATING
────────
  create [name...]   (default command; alias: start)
    Create a new worktree and branch. Prompts for a name if not given.
    With --base <branch> before the command, cuts the worktree from that
    branch and shows no base branch menu.
    Example: worktree create user-authentication
    Example: worktree user-authentication
    Example: worktree --base develop create user-authentication

MANAGING
────────
  abort
    Remove a worktree and delete its branch without merging.
    Closes the JetBrains project first, as merge does, and removes nothing
    if that fails.
    If run from inside a worktree, uses it automatically.
    If run from main, presents a list to choose from.
    Example: worktree abort

  update (alias: rebase)
    Bring a worktree branch up to date: rebase it onto main and run the
    project's tests on the result. Does not merge. Run it whenever main
    has moved, so a bad interaction between your branch and main surfaces
    while its cause is still just the rebase.
    If run from inside a worktree, uses it automatically.
    If run from main, presents a list to choose from.
    Example: worktree update

  merge
    Rebase a worktree branch onto main, run the project's tests on the
    rebased tree, and merge only if they pass — then clean up. Because the
    merge is a fast-forward, the tree that lands is the rebased one, which
    nothing else tests.
    If the worktree has a .idea directory and an executable
    scripts/close-ide-project.sh, runs that script first to close the
    JetBrains project, and merges nothing if it fails. Without the script,
    asks you to close the project.
    If run from inside a worktree, uses it automatically.
    If run from main, presents a list to choose from.
    Example: worktree merge

  clean (alias: cleanup)
    Find and remove worktree leftovers. Checks four things:
      1. Stale git registrations — worktrees git tracks but whose
         directories no longer exist on disk. Offers to remove
         each one with its branch and stashes, warning first if the
         branch has commits that are not in main.
      2. Merged worktrees — registered worktrees whose branches are
         already merged into main (e.g. via a GitHub PR). Offers to
         remove the directory and delete the branch. Closes the
         JetBrains project first, as merge does, and stops if that
         fails. Keeps a worktree that has uncommitted changes or
         untracked files.
      3. Orphaned directories — directories in the worktree base
         folder that aren't registered with git. Offers to delete.
      4. Orphaned stashes — stashes made on a branch that no longer
         exists. Offers to drop them.
    Each item requires individual confirmation before removal. Locked
    worktrees are left alone.
    Example: worktree clean

NAVIGATING
──────────
  list
    Show all worktrees with their paths and branches.
    Example: worktree list

  switch [partial-name]
    Switch to a different worktree (cds into it).
    Example: worktree switch auth

FLAGS
─────
  --step
    Pause after each git operation and ask whether to continue.
    Useful for verifying changes step by step.
    Example: worktree --step merge

  --ide-closed
    State that the JetBrains project of the worktree is already closed, so
    merge, abort and clean neither close it nor ask you to close it.
    Inside a worktree, merge then asks nothing, and a script can run it,
    unless a file in .worktree-files changed in both directories.
    Example: worktree --ide-closed merge

HELP AND INFO
─────────────
  -h | --help
    Show this command reference.

  --version | -v
    Show the script version.

SETUP
─────
  Add to ~/.zshrc or ~/.bashrc:
    worktree() { source /path/to/worktree.sh "$@"; }

  Optional settings in ~/.worktree-settings:
    WT_TEST_CMD=<command>    (test command for update and merge, all projects)

TESTS
─────
  update and merge run the project's test command on the rebased tree. The
  command comes from, in order:
    1. WT_TEST_CMD in the environment or ~/.worktree-settings
    2. a .worktree-test file in the worktree being tested, holding the
       command — commit it to the base branch so every worktree has it
  A project with neither configured skips the tests, with a notice — so this
  is opt-in per project and changes nothing for projects that ignore it.

  The command runs from the worktree's own directory, via bash. It is trusted
  shell code, exactly like ~/.worktree-settings, which is sourced.
  Example .worktree-test:  ./scripts/test.sh unit

EXTRA FILES
───────────
  A .worktree-files file in the project lists git-ignored files, one path
  per line from the project root; lines that start with # are comments.
  create copies each one into the new worktree. merge and clean copy back
  the ones the worktree changed, before they remove it, and ask which copy
  to keep when the main directory's changed too. abort copies nothing back.
  Commit the file to the base branch so every worktree has it.
  Example .worktree-files:  data/development.sqlite3

PROJECT COMMANDS
────────────────
  A .worktree-commands file in the project holds shell commands to run
  before or after create, update, merge, abort and clean, in sections. A
  section can name several commands:
    [before merge, abort, clean]
    ./scripts/stop-server.sh

    [after create]
    npm install
  A section runs via bash and stops at its first command that fails. If
  that is a section before a command, the command stops too.
  Commands run in the worktree. Those before create, and those after
  merge, abort and clean, run in the main directory. They can read
  WT_MAIN_DIR, WT_WORKTREE_DIR and WT_BRANCH.
  For clean, they run for each merged worktree it removes.
  Commit the file to the base branch so every worktree has it.

TIPS
────
  . Worktree directories are siblings of the project: ../<project>-worktrees/
  . Branch names follow the pattern: <slugified-name>
  . abort, update and merge work from inside a worktree OR from the main directory
END_OF_HELP
}

# ── Command: version ──────────────────────────────────────────────────────────

_wt_cmd_version() {
  echo "Worktree v${_WT_VERSION}"
}

# ── Main dispatch ─────────────────────────────────────────────────────────────

_wt_check_deps || return 1
_wt_load_settings

# Parse global flags
while true; do
  case "${1:-}" in
    --step) _WT_STEP=true; shift ;;
    --ide-closed) _WT_IDE_CLOSED=true; shift ;;
    --base)
      if [[ -z "${2:-}" ]]; then
        echo "worktree: --base needs a branch name" >&2
        return 1
      fi
      _WT_BASE="$2"; shift 2 ;;
    *) break ;;
  esac
done

_wt_cmd="${1:-create}"
[[ $# -gt 0 ]] && shift

# Normalize aliases
[[ "$_wt_cmd" == "start" ]]   && _wt_cmd="create"
[[ "$_wt_cmd" == "cleanup" ]] && _wt_cmd="clean"
[[ "$_wt_cmd" == "rebase" ]]  && _wt_cmd="update"

case "$_wt_cmd" in
  create)  _wt_cmd_create "$@" ;;
  merge)   _wt_cmd_merge ;;
  update)  _wt_cmd_update ;;
  abort)   _wt_cmd_abort ;;
  clean)   _wt_cmd_clean ;;
  list)    _wt_cmd_list ;;
  switch)  _wt_cmd_switch "$@" ;;
  -h|--help) _wt_cmd_help ;;
  --version|-v) _wt_cmd_version ;;
  *)
    echo "worktree: unknown command '$_wt_cmd'" >&2
    echo "Run 'worktree --help' for usage." >&2
    return 1
    ;;
esac

# Propagate the command's status. Without this the sourced script's status is whatever the
# last statement returned (the unset below, always 0), so a failed merge or update reported
# success to any caller that checked — invisible interactively, fatal for scripted callers.
_wt_status=$?
unset _wt_cmd
return $_wt_status
