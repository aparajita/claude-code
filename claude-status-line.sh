#!/bin/bash
# Claude Code status line generator
# Reads context from stdin and outputs formatted status line

set -euo pipefail

readonly RED=$'\033[31m'
readonly GREEN=$'\033[32m'
readonly YELLOW=$'\033[33m'
readonly BLUE=$'\033[34m'
readonly MAGENTA=$'\033[35m'
readonly CYAN=$'\033[36m'
readonly GRAY=$'\033[90m'
readonly RESET=$'\033[0m'
readonly SEPARATOR="${GRAY} | ${RESET}"

readonly SECONDS_PER_MINUTE=60
readonly MINUTES_PER_HOUR=60
readonly HOURS_PER_DAY=24
readonly MINUTES_PER_DAY=$((HOURS_PER_DAY * MINUTES_PER_HOUR))
readonly FIVE_HOUR_MINUTES=$((5 * MINUTES_PER_HOUR))
readonly WEEK_MINUTES=$((7 * MINUTES_PER_DAY))
readonly WEEK_SECONDS=$((WEEK_MINUTES * SECONDS_PER_MINUTE))
readonly FULL_PERCENT=100

readonly CONTEXT_GREEN_MAX=40
readonly CONTEXT_YELLOW_MAX=50
readonly RATE_GREEN_MAX=60
readonly RATE_YELLOW_MAX=80
readonly PACE_GREEN_MAX=94
readonly PACE_YELLOW_MAX=100
readonly PACE_START_HOURS=12
readonly PACE_START_SECONDS=$((PACE_START_HOURS * MINUTES_PER_HOUR * SECONDS_PER_MINUTE))
readonly CACHE_YELLOW_MAX_MINUTES=10
readonly CACHE_RED_MAX_MINUTES=2

# Both arguments are non-negative integers.
rounded_quotient() {
  local dividend="$1" divisor="$2"

  printf '%d' $(((2 * dividend + divisor) / (2 * divisor)))
}

color_for() {
  local value="$1" green_max="$2" yellow_max="$3"

  if ((value <= green_max)); then
    printf '%s' "$GREEN"
  elif ((value <= yellow_max)); then
    printf '%s' "$YELLOW"
  else
    printf '%s' "$RED"
  fi
}

# Rounds up, so the last partial minute is 1, not 0.
minutes_until() {
  local time="$1" now="$2"
  local seconds=$((time - now))

  if ((seconds <= 0)); then
    printf '0'
  else
    printf '%d' $(((seconds + SECONDS_PER_MINUTE - 1) / SECONDS_PER_MINUTE))
  fi
}

format_duration() {
  local minutes="$1"
  local hours=$((minutes / MINUTES_PER_HOUR))

  if ((minutes >= MINUTES_PER_DAY)); then
    printf '%dd %dh' $((hours / HOURS_PER_DAY)) $((hours % HOURS_PER_DAY))
  elif ((hours > 0)); then
    printf '%dh %dm' "$hours" $((minutes % MINUTES_PER_HOUR))
  else
    printf '%dm' "$minutes"
  fi
}

usage_segment() {
  local label="$1" color="$2" text="$3"

  printf '%s%s: %s%s%s%s' "$GRAY" "$label" "$RESET" "$color" "$text" "$RESET"
}

reset_details() {
  local resets_at="$1" now="$2" period_minutes="$3"
  local minutes elapsed
  minutes=$(minutes_until "$resets_at" "$now")
  elapsed=$(rounded_quotient $(((period_minutes - minutes) * FULL_PERCENT)) "$period_minutes")

  printf '%s/%d%% (%s)%s' "$GRAY" "$elapsed" "$(format_duration "$minutes")" "$RESET"
}

cache_segment() {
  local expires_at="$1" now="$2"
  local minutes
  minutes=$(minutes_until "$expires_at" "$now")

  if ((minutes == 0)); then
    usage_segment "Cache" "$RED" "expired"
  elif ((minutes <= CACHE_RED_MAX_MINUTES)); then
    usage_segment "Cache" "$RED" "${minutes}m"
  elif ((minutes <= CACHE_YELLOW_MAX_MINUTES)); then
    usage_segment "Cache" "$YELLOW" "${minutes}m"
  else
    usage_segment "Cache" "$GREEN" "${minutes}m"
  fi
}

# An empty resets_at means that the limit has no reset time.
five_hour_segment() {
  local percent="$1" resets_at="$2" now="$3"

  usage_segment "5h" "$(color_for "$percent" "$RATE_GREEN_MAX" "$RATE_YELLOW_MAX")" "${percent}%"

  if [[ -n "$resets_at" ]]; then
    reset_details "$resets_at" "$now" "$FIVE_HOUR_MINUTES"
  fi
}

# The color comes from the pace: the use so far, projected to the end of the
# week at the same rate. There is no color until the week is far enough along
# for its pace to mean anything. An empty resets_at means that the limit has no
# reset time, and the color then comes from the plain percentage.
weekly_segment() {
  local percent="$1" resets_at="$2" now="$3"
  local elapsed_seconds pace color=""

  if [[ -z "$resets_at" ]]; then
    usage_segment "Week" "$(color_for "$percent" "$RATE_GREEN_MAX" "$RATE_YELLOW_MAX")" "${percent}%"
    return
  fi

  elapsed_seconds=$((now - (resets_at - WEEK_SECONDS)))

  if ((elapsed_seconds >= PACE_START_SECONDS)); then
    pace=$(rounded_quotient $((percent * WEEK_SECONDS)) "$elapsed_seconds")
    color=$(color_for "$pace" "$PACE_GREEN_MAX" "$PACE_YELLOW_MAX")
  fi

  usage_segment "Week" "$color" "${percent}%"
  reset_details "$resets_at" "$now" "$WEEK_MINUTES"
}

git_in() {
  local dir="$1"
  shift

  git -C "$dir" --no-optional-locks "$@" 2>/dev/null
}

is_linked_worktree() {
  local dir="$1"
  local git_dir common_dir

  git_dir=$(git_in "$dir" rev-parse --path-format=absolute --git-dir) || return 1
  common_dir=$(git_in "$dir" rev-parse --path-format=absolute --git-common-dir) || return 1
  [[ "$git_dir" != "$common_dir" ]]
}

directory_segment() {
  local dir="$1"
  local indicator=""

  if is_linked_worktree "$dir"; then
    indicator="🌲"
  fi

  printf '%s%s%s%s' "$BLUE" "${dir##*/}" "$indicator" "$RESET"
}

# Prints nothing outside a git repository.
branch_segment() {
  local dir="$1"
  local branch dirty=""

  branch=$(git_in "$dir" branch --show-current) || return 0

  if [[ -z "$branch" ]]; then
    branch=$(git_in "$dir" rev-parse --short HEAD) || return 0
  fi

  if [[ -n "$(git_in "$dir" status --porcelain)" ]]; then
    dirty="${RED}*"
  fi

  printf '%s%s%s%s' "$MAGENTA" "$branch" "$dirty" "$RESET"
}

session_line() {
  local model="$1" effort="$2" cwd="$3"
  local branch

  if [[ -n "$effort" ]]; then
    model="$model [$effort]"
  fi

  printf '%s%s%s%s' "$CYAN" "$model" "$RESET" "$SEPARATOR"
  directory_segment "$cwd"
  branch=$(branch_segment "$cwd")

  if [[ -n "$branch" ]]; then
    printf '%s%s' "$SEPARATOR" "$branch"
  fi

  printf '\n'
}

# Every argument after the first may be empty, which leaves out what it measures.
usage_line() {
  local context="$1" cache_expires_at="$2"
  local five_hour="$3" five_hour_resets_at="$4"
  local weekly="$5" weekly_resets_at="$6"
  local now
  now=$(date +%s)

  usage_segment "Context" "$(color_for "$context" "$CONTEXT_GREEN_MAX" "$CONTEXT_YELLOW_MAX")" "${context}%"

  if [[ -n "$cache_expires_at" ]]; then
    printf '%s' "$SEPARATOR"
    cache_segment "$cache_expires_at" "$now"
  fi

  if [[ -n "$five_hour" ]]; then
    printf '%s' "$SEPARATOR"
    five_hour_segment "$five_hour" "$five_hour_resets_at" "$now"
  fi

  if [[ -n "$weekly" ]]; then
    printf '%s' "$SEPARATOR"
    weekly_segment "$weekly" "$weekly_resets_at" "$now"
  fi

  printf '\n'
}

main() {
  local cwd model effort context cache_expires_at
  local five_hour five_hour_resets_at weekly weekly_resets_at

  {
    IFS= read -r cwd
    IFS= read -r model
    IFS= read -r effort
    IFS= read -r context
    IFS= read -r cache_expires_at
    IFS= read -r five_hour
    IFS= read -r five_hour_resets_at
    IFS= read -r weekly
    IFS= read -r weekly_resets_at
  } < <(jq -r '
    def whole: if . == null then "" else round end;
    .workspace.current_dir,
    .model.display_name,
    (.effort.level // ""),
    (.context_window.used_percentage // 0 | round),
    (.prompt_cache.expires_at | whole),
    (.rate_limits.five_hour | (.used_percentage | whole), (.resets_at | whole)),
    (.rate_limits.seven_day | (.used_percentage | whole), (.resets_at | whole))
  ')

  session_line "$model" "$effort" "$cwd"
  usage_line "$context" "$cache_expires_at" \
    "$five_hour" "$five_hour_resets_at" "$weekly" "$weekly_resets_at"
}

main
