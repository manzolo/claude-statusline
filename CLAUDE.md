# CLAUDE.md

Guidance for Claude Code when working in this repo.

## What this is

A single POSIX shell script (`statusline-command.sh`) that Claude Code invokes
on session events (new message, `/compact`, limit resets...; debounced 300 ms).
It reads a JSON status payload on stdin and writes up to two ANSI-styled rows:
model · context bar · directory · git · PR, then limits · prompt cache · docker · VMs.

`install.sh` deploys the script to `~/.claude/statusline-command.sh` and wires
it into `~/.claude/settings.json` under the `statusLine` key.

## Hard constraints

- **POSIX sh, not bash.** Shebang is `#!/bin/sh`. No `[[ ]]`, no `$'...'`, no
  arrays, no `local`. Use `printf` instead of `echo -e`. Parameter expansion
  patterns must work in dash.
- **Performance matters.** The script runs on every render. Each subprocess
  (`jq`, `git`, `docker`, `stat`) costs a fork+exec. Don't add fork-heavy
  steps without caching them.
- **At most two rows, no trailing newline.** The second row is printed only if
  it has content.
- **Always exit 0.** A non-zero exit code makes Claude Code blank the statusline.

## Input JSON shape

Reference: https://code.claude.com/docs/en/statusline

Fields the script reads from stdin (all optional, defaults in the jq block; the
order of the jq list and of the `read` list must match):

```
.version
.workspace.current_dir (fallback .cwd)
.model.display_name
.effort.level, .fast_mode
.context_window.{context_window_size,used_percentage}
.context_window.current_usage.{input,cache_creation_input,cache_read_input,output}_tokens
.rate_limits.{five_hour,seven_day}.{used_percentage,resets_at}
.prompt_cache.{caching_observed,warm,hit_ratio,recache_tokens_if_cold}
.pr.{number,url,review_state}
```

`used_percentage` may be a float — `| floor` in jq keeps shell arithmetic
safe. `cwd` may be empty for non-project sessions; git/docker sections must
degrade silently.

## Context-percentage display

The bar shows the percentage *toward auto-compaction*, not raw window fill.

- Claude Code >= 2.1.336: `used_percentage` is already relative to the
  auto-compact window. Use it as is; rescaling it again overstates by 25%.
- Older versions: it was relative to `context_window_size`, so the script takes
  `max(used_percentage, tokens / ctx_size)` and divides by
  `CSL_COMPACT_THRESHOLD` (default 80, tuned on observed compactions at 80-83%).
- Token K/K is raw counts (output included) over the raw window size, so 100%
  on the bar does *not* mean used_K == total_K.

## VM count

Counts one `*.xml` per running VM in `/run/libvirt/qemu/` (`qemu:///system`) and
`$XDG_RUNTIME_DIR/libvirt/qemu/run/` (`qemu:///session`). Not
`*.pid`: `driver.pid` is libvirt's own, and a VM with a virtiofs share has a
second one for virtiofsd. No fork, so no cache.
`CSL_LIBVIRT_DIR` and `CSL_LIBVIRT_SESSION_DIR` override them, for tests.

## Local section

`~/.claude/statusline-local.sh` (override: `CSL_LOCAL_SCRIPT`) is an optional
user script: same JSON on stdin, first line of output appended to the second row,
`timeout 2`, uncached. Machine-specific or private sections go there, not here.

## Cache layout

- Directory: `/tmp/claude-statusline-<uid>/`
- TTL: `CACHE_TTL=3` seconds
- Files:
  - `git-<cksum-of-cwd>` — 4 lines: branch, dirty_count, ahead, behind
  - `docker` — single integer: running container count
- `file_age()` uses `stat -c %Y` (GNU) with `stat -f %m` fallback (BSD/macOS).
- If `mkdir -p` fails, `cache_dir` is blanked and the script still works
  uncached.

The 3s TTL is the deliberate tradeoff: invisible staleness, no fork storm.
Don't lower it without measuring.

## ANSI handling

Colors are pre-expanded once at the top (`ESC=$(printf '\033')`) and used as
plain string variables with `printf '%s'`. Do **not** reintroduce `printf
'%b'` — it interprets backslashes in arbitrary values (branch names,
directory names) and is the bug the rewrite fixed.

## Testing

Pipe a representative payload to the script and eyeball the output:

```sh
echo '{"version":"2.1.358","cwd":"/tmp","model":{"display_name":"Claude Opus 5.6"},"context_window":{"context_window_size":200000,"used_percentage":42,"current_usage":{"input_tokens":10000,"cache_creation_input_tokens":5000,"cache_read_input_tokens":60000,"output_tokens":2000}}}' \
  | ./statusline-command.sh; echo
```

To see live changes inside Claude Code, copy the repo file over the installed
one (settings.json already points there):

```sh
cp statusline-command.sh ~/.claude/statusline-command.sh
```

Benchmark before/after when touching the hot path:

```sh
/usr/bin/time -f "%es" sh -c 'for i in $(seq 1 10); do echo "$INPUT" | ./statusline-command.sh > /dev/null; done'
```

## Editing notes

- Don't add new top-level dependencies. Keep the requirements list as-is:
  `jq` required; `git`, `docker` optional and gated by `command -v`.
- New sections should respect the `SEP` separator pattern and be hidden when
  empty (no dangling separators).
- If a feature needs config, prefer an env var with a safe default (e.g.
  `CSL_SOMETHING=0` to disable) — there's no config file.
