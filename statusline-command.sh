#!/bin/sh
# Claude Code statusline — single jq call + cached git/docker checks

# --- color constants (pre-expanded; safe with printf '%s') ---
ESC=$(printf '\033')
C_RESET="${ESC}[0m"
C_DIM="${ESC}[90m"
C_RED="${ESC}[31m"
C_GREEN="${ESC}[32m"
C_YELLOW="${ESC}[33m"
C_BLUE="${ESC}[34m"
C_MAGENTA="${ESC}[35m"
C_CYAN="${ESC}[36m"
SEP=" ${C_DIM}│${C_RESET} "
TAB=$(printf '\t')
BEL=$(printf '\007')

input=$(cat)

if ! command -v jq >/dev/null 2>&1; then
    printf '%sstatusline: install jq%s' "$C_RED" "$C_RESET"
    exit 0
fi

# --- single jq invocation, one field per line ---
fields=$(printf '%s' "$input" | jq -r '
    # used_percentage is relative to the auto-compact window since 2.1.336;
    # an unknown version is treated as current.
    ((.version // "") | [scan("[0-9]+") | tonumber] | .[0:3]
        | if length < 3 or . >= [2,1,336] then 1 else 0 end),
    (.workspace.current_dir // .cwd // ""),
    (.model.display_name // ""),
    (.context_window.context_window_size // 0 | floor),
    (.context_window.used_percentage // 0 | floor),
    (.context_window.current_usage.input_tokens // 0 | floor),
    (.context_window.current_usage.cache_creation_input_tokens // 0 | floor),
    (.context_window.current_usage.cache_read_input_tokens // 0 | floor),
    (.context_window.current_usage.output_tokens // 0 | floor),
    (.effort.level // ""),
    (.fast_mode // false),
    (.rate_limits.five_hour.used_percentage | if . == null then "" else floor end),
    (.rate_limits.five_hour.resets_at | if . == null then "" else (try strflocaltime("%H:%M") catch "") end),
    (.rate_limits.seven_day.used_percentage | if . == null then "" else floor end),
    (.rate_limits.seven_day.resets_at | if . == null then "" else (try strflocaltime("%d/%m") catch "") end),
    (.prompt_cache | if . == null or .caching_observed != true then "" else .warm end),
    (.prompt_cache.hit_ratio | if . == null then "" else . * 100 | floor end),
    (.prompt_cache.recache_tokens_if_cold // 0 | floor),
    (.pr.number // ""),
    (.pr.url // ""),
    (.pr.review_state // "")
' 2>/dev/null)

{
    IFS= read -r pct_is_compact
    IFS= read -r cwd
    IFS= read -r model
    IFS= read -r ctx_size
    IFS= read -r api_pct
    IFS= read -r input_t
    IFS= read -r cache_c
    IFS= read -r cache_r
    IFS= read -r output_t
    IFS= read -r effort
    IFS= read -r fast_mode
    IFS= read -r h5_pct
    IFS= read -r h5_reset
    IFS= read -r d7_pct
    IFS= read -r d7_reset
    IFS= read -r cache_warm
    IFS= read -r cache_hit
    IFS= read -r cache_cold_t
    IFS= read -r pr_num
    IFS= read -r pr_url
    IFS= read -r pr_state
} <<EOF
$fields
EOF

: "${pct_is_compact:=1}" "${ctx_size:=0}" "${api_pct:=0}" "${cache_cold_t:=0}"
: "${input_t:=0}" "${cache_c:=0}" "${cache_r:=0}" "${output_t:=0}"

# --- context % toward auto-compaction ---
total=$((input_t + cache_c + cache_r + output_t))
if [ "$pct_is_compact" = 1 ]; then
    # Claude Code >= 2.1.336 already reports the % of the auto-compact window.
    used=$api_pct
else
    # Older versions report the % of the raw window: rescale it so that 100%
    # means "compaction is about to fire" (threshold in % of the raw window).
    COMPACT_THRESHOLD=${CSL_COMPACT_THRESHOLD:-80}
    used=$api_pct
    if [ "$ctx_size" -gt 0 ]; then
        raw_calc=$((total * 100 / ctx_size))
        [ "$raw_calc" -gt "$used" ] && used=$raw_calc
    fi
    [ "$COMPACT_THRESHOLD" -gt 0 ] && used=$((used * 100 / COMPACT_THRESHOLD))
fi
[ "$used" -gt 100 ] && used=100

# --- cache helpers (TTL = 3s) ---
CACHE_TTL=3
cache_dir="/tmp/claude-statusline-$(id -u 2>/dev/null || echo 0)"
mkdir -p "$cache_dir" 2>/dev/null || cache_dir=""

file_age() {
    { [ -n "$cache_dir" ] && [ -f "$1" ]; } || { echo 99999; return; }
    now=$(date +%s)
    mtime=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0)
    echo $((now - mtime))
}

cwd_hash=$(printf '%s' "$cwd" | cksum | cut -d' ' -f1)
git_cache="$cache_dir/git-$cwd_hash"
docker_cache="$cache_dir/docker"

# --- git info (cached) ---
branch=""; dirty_count=0; ahead=0; behind=0
if [ -n "$cwd" ]; then
    if [ "$(file_age "$git_cache")" -lt "$CACHE_TTL" ]; then
        {
            IFS= read -r branch
            IFS= read -r dirty_count
            IFS= read -r ahead
            IFS= read -r behind
        } < "$git_cache"
    elif git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        branch=$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null \
                 || git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
        dirty_count=$(git --no-optional-locks -C "$cwd" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
        ab=$(git -C "$cwd" rev-list --left-right --count @{u}...HEAD 2>/dev/null)
        if [ -n "$ab" ]; then
            behind=${ab%%${TAB}*}
            ahead=${ab##*${TAB}}
        fi
        [ -n "$cache_dir" ] && printf '%s\n%s\n%s\n%s\n' \
            "$branch" "$dirty_count" "$ahead" "$behind" > "$git_cache" 2>/dev/null
    fi
fi
: "${dirty_count:=0}" "${ahead:=0}" "${behind:=0}"

# --- docker info (cached) ---
docker_running=0
if [ "$(file_age "$docker_cache")" -lt "$CACHE_TTL" ]; then
    docker_running=$(cat "$docker_cache" 2>/dev/null)
elif command -v docker >/dev/null 2>&1; then
    # A stuck daemon must not blank the whole statusline.
    if command -v timeout >/dev/null 2>&1; then
        docker_running=$(timeout 2 docker ps -q 2>/dev/null | wc -l | tr -d ' ')
    else
        docker_running=$(docker ps -q 2>/dev/null | wc -l | tr -d ' ')
    fi
    [ -n "$cache_dir" ] && printf '%s' "$docker_running" > "$docker_cache" 2>/dev/null
fi
: "${docker_running:=0}"

# --- running libvirt VMs (qemu:///system and qemu:///session) ---
# libvirt keeps one <name>.xml per running VM: a glob needs no fork, no cache.
# Not *.pid: virtiofsd and libvirt itself leave theirs in the same directory.
vm_running=0
for f in "${CSL_LIBVIRT_DIR:-/run/libvirt/qemu}"/*.xml \
         "${CSL_LIBVIRT_SESSION_DIR:-${XDG_RUNTIME_DIR:-/nonexistent}/libvirt/qemu/run}"/*.xml; do
    [ -e "$f" ] && vm_running=$((vm_running + 1))
done

# --- render ---
# Sets $color for a 0-100 usage value: green, yellow from 60, red from 90.
usage_color() {
    if   [ "$1" -ge 90 ]; then color=$C_RED
    elif [ "$1" -ge 60 ]; then color=$C_YELLOW
    else                       color=$C_GREEN
    fi
}

: "${model:=Claude}"
model_info="${C_CYAN}${model#Claude }${C_RESET}"
[ -n "$effort" ] && model_info="${model_info} ${C_DIM}${effort}${C_RESET}"
[ "$fast_mode" = true ] && model_info="${model_info} ${C_YELLOW}fast${C_RESET}"
dir=${cwd##*/}
: "${dir:=/}"

ctx=""
if [ "$ctx_size" -gt 0 ]; then
    pct=$used
    filled=$((pct / 20))
    [ "$filled" -gt 5 ] && filled=5
    [ "$filled" -lt 0 ] && filled=0
    empty=$((5 - filled))
    bar=""
    i=0; while [ $i -lt $filled ]; do bar="${bar}▰"; i=$((i+1)); done
    i=0; while [ $i -lt $empty  ]; do bar="${bar}▱"; i=$((i+1)); done
    usage_color "$pct"
    # Token display uses real counts and the raw window size; the bar % is
    # normalized to compaction so 100% ≠ ctx_size by design.
    total_k=$(( (ctx_size + 500) / 1000 ))
    used_k=$(( (total + 500) / 1000 ))
    ctx="${SEP}🧠 ${color}${bar} ${pct}%"
    # Drop the token counts on narrow terminals.
    [ "${COLUMNS:-120}" -ge 100 ] && ctx="${ctx} ${used_k}K/${total_k}K"
    ctx="${ctx}${C_RESET}"
fi

branch_info=""
if [ -n "$branch" ]; then
    extras=""
    [ "$dirty_count" -gt 0 ] && extras="${extras} ${C_YELLOW}*${dirty_count}${C_RESET}"
    [ "$ahead"       -gt 0 ] && extras="${extras} ${C_GREEN}↑${ahead}${C_RESET}"
    [ "$behind"      -gt 0 ] && extras="${extras} ${C_RED}↓${behind}${C_RESET}"
    branch_info="${SEP}📌 ${C_MAGENTA}${branch}${C_RESET}${extras}"
fi

pr_info=""
if [ -n "$pr_num" ]; then
    case $pr_state in
        approved)          color=$C_GREEN ;;
        changes_requested) color=$C_RED ;;
        draft)             color=$C_DIM ;;
        *)                 color=$C_YELLOW ;;
    esac
    # OSC 8 hyperlink (Ctrl/Cmd+click); plain text where unsupported.
    pr_info="${SEP}${color}${ESC}]8;;${pr_url}${BEL}PR #${pr_num}${ESC}]8;;${BEL}${C_RESET}"
fi

# --- second row: consumption; every section is optional ---
row2=""
add2() { row2="${row2:+${row2}${SEP}}$1"; }

limits=""
if [ -n "$h5_pct" ]; then
    usage_color "$h5_pct"
    limits="5h ${color}${h5_pct}%${C_RESET}${h5_reset:+ ${C_DIM}→${h5_reset}${C_RESET}}"
fi
if [ -n "$d7_pct" ]; then
    usage_color "$d7_pct"
    limits="${limits:+${limits}  }7d ${color}${d7_pct}%${C_RESET}${d7_reset:+ ${C_DIM}→${d7_reset}${C_RESET}}"
fi
[ -n "$limits" ] && add2 "⏳ ${limits}"

if [ "$cache_warm" = true ]; then
    [ -n "$cache_hit" ] && add2 "🔥 ${C_DIM}cache ${cache_hit}%${C_RESET}"
elif [ "$cache_warm" = false ]; then
    cold="cache cold"
    [ "$cache_cold_t" -gt 0 ] && cold="${cold} ($(( (cache_cold_t + 500) / 1000 ))K to rewrite)"
    add2 "🧊 ${C_YELLOW}${cold}${C_RESET}"
fi

[ "$docker_running" -gt 0 ] && add2 "🐳 ${C_CYAN}${docker_running}${C_RESET}"
[ "$vm_running" -gt 0 ] && add2 "💻 ${C_CYAN}${vm_running}${C_RESET}"

# --- optional local section: first line printed by a script of your own ---
# It gets the same JSON on stdin, and survives updates of this file.
local_script=${CSL_LOCAL_SCRIPT:-$HOME/.claude/statusline-local.sh}
if [ -r "$local_script" ]; then
    if command -v timeout >/dev/null 2>&1; then
        local_info=$(printf '%s' "$input" | timeout 2 sh "$local_script" 2>/dev/null | head -n 1)
    else
        local_info=$(printf '%s' "$input" | sh "$local_script" 2>/dev/null | head -n 1)
    fi
    [ -n "$local_info" ] && add2 "${local_info}${C_RESET}"
fi

printf '%s%s%s📁 %s%s%s%s%s' \
    "$model_info" "$ctx" "$SEP" \
    "$C_BLUE" "$dir" "$C_RESET" \
    "$branch_info" "$pr_info"
[ -n "$row2" ] && printf '\n%s' "$row2"
exit 0
