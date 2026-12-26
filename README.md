# Claude Code Statusline

A custom statusline for [Claude Code](https://docs.anthropic.com/en/docs/claude-code) with icons, context window usage, git info, and Docker container count.

## Preview

```
Opus 5.6 high │ 🧠 ▰▰▱▱▱ 42% 84K/200K │ 📁 my-project │ 📌 main *3 ↑2 ↓1 │ PR #12
⏳ 5h 23% →18:30  7d 41% →31/12 │ 🔥 cache 91% │ 🐳 3 │ 💻 2
```

## Features

| Section | Description |
|---------|-------------|
| Model | Active model, effort level, `fast` when fast mode is on |
| 🧠 Context | Visual bar + % toward auto-compaction + used/total tokens |
| 📁 Directory | Current project folder name |
| 📌 Git branch | Branch name, dirty file count (`*N`), ahead/behind upstream (`↑N ↓N`) |
| PR | Open pull request, clickable, coloured by review state |
| ⏳ Limits | 5-hour and 7-day usage with reset time/date (Pro/Max plans) |
| 🔥 / 🧊 Cache | Prompt cache hit ratio, or a warning when it went cold and how many tokens the next message rewrites |
| 🐳 Docker | Running container count |
| 💻 libvirt | Running VM count (`qemu:///system` and `qemu:///session`) |
| Local | Whatever your own `~/.claude/statusline-local.sh` prints (optional) |

Sections without data are hidden; if the second row is empty, only one is printed.
Below 100 columns the token counts are dropped.

Git and Docker checks are cached for ~3s in `/tmp/claude-statusline-<uid>/` to keep renders fast on large repos.

Colors of the context bar and of the limits:
- **Green** < 60%
- **Yellow** 60-89%
- **Red** >= 90%

The context bar reaches **100%** when auto-compaction is about to fire. Since
Claude Code 2.1.336 this is the percentage Claude Code reports itself. On older
versions the script estimates it from the raw window, assuming compaction at 80%:
`CSL_COMPACT_THRESHOLD` overrides that value and has no effect on newer versions.
The `K/K` counter always shows raw tokens against the raw window size.

## Quick Install

```bash
curl -fsSL https://raw.githubusercontent.com/manzolo/claude-statusline/main/install.sh | sh
```

If you'd rather not pipe a remote script to your shell, this self-contained
one-liner does the same work inline (download + register in `settings.json`):

```bash
mkdir -p ~/.claude && \
  curl -fsSL https://raw.githubusercontent.com/manzolo/claude-statusline/main/statusline-command.sh \
       -o ~/.claude/statusline-command.sh && \
  chmod +x ~/.claude/statusline-command.sh && \
  tmp=$(mktemp) && \
  jq --arg cmd "bash $HOME/.claude/statusline-command.sh" \
     '. + {statusLine:{type:"command",command:$cmd}}' \
     ~/.claude/settings.json 2>/dev/null > "$tmp" || \
  jq -n --arg cmd "bash $HOME/.claude/statusline-command.sh" \
     '{statusLine:{type:"command",command:$cmd}}' > "$tmp"; \
  mv "$tmp" ~/.claude/settings.json
```

## Update

Pull the latest `statusline-command.sh` over the installed one (leaves
`settings.json` untouched):

```bash
curl -fsSL https://raw.githubusercontent.com/manzolo/claude-statusline/main/statusline-command.sh \
  -o ~/.claude/statusline-command.sh && chmod +x ~/.claude/statusline-command.sh
```

## Manual Install

1. Copy the script:

```bash
curl -fsSL https://raw.githubusercontent.com/manzolo/claude-statusline/main/statusline-command.sh -o ~/.claude/statusline-command.sh
```

2. Add to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash ~/.claude/statusline-command.sh"
  }
}
```

3. Restart Claude Code.

Optional: Claude Code runs the script only when something happens in the session,
so git, Docker and VM counts go stale while it is idle. Add
`"refreshInterval": 10` to `statusLine` to also refresh every 10 seconds.

## Local section

To add something of your own without forking the script, create
`~/.claude/statusline-local.sh` (or point `CSL_LOCAL_SCRIPT` elsewhere). It is run
with `sh`, receives the statusline JSON on stdin, and the first line it prints is
appended to the second row. ANSI colors are fine; print nothing to stay hidden.
It has 2 seconds to finish, and updates never touch it.

```sh
#!/bin/sh
printf '🔑 %s' "$(ssh-add -l 2>/dev/null | grep -c SHA256)"
```

## Requirements

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
- `jq` (for JSON parsing)
- `git` (optional, for branch info)
- `docker` (optional, for container count)

## Uninstall

Remove the script and strip the `statusLine` key from `settings.json` in one
shot:

```bash
rm -f ~/.claude/statusline-command.sh && \
  tmp=$(mktemp) && \
  jq 'del(.statusLine)' ~/.claude/settings.json > "$tmp" && \
  mv "$tmp" ~/.claude/settings.json
```

## License

MIT
