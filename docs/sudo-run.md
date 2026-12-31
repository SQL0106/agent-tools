# sudo-run

Single entry point for commands that need privileges. Why it exists: once opencode runs as a service (`opencode serve --service`, PPID 1)
its process env has no `SUDO_PASS`, so the old
`echo "$SUDO_PASS" | sudo -S -p '' <cmd>` always fails in agent sessions with an empty password.

**Source**: `bin/sudo-run` (symlinked to `~/.local/bin/sudo-run` after install).

## Usage

```sh
sudo-run --help
sudo-run --check                 # diagnose the source and one privilege test; takes no command
sudo-run <command> [args...]     # execute
```

`--check` takes **no** command: any extra operand prints an error plus usage and exits 2
(with no diagnostic or command run). Use `--` before a command name that starts with `-`.

Exit codes:

- the command's own exit code is passed through unchanged (`systemctl`'s 3, `apt`'s 100, etc.);
- `--check` exits 0 when the privilege test (`id -u`) succeeds and 1 when it fails;
- usage errors (no command, unknown option, extra operand after `--check`) exit 2;
- if no source is available and the command is not on the `sudo -n` allowlist, sudo itself errors out, rc≠0;
- success/failure is judged **by rc only**, never by matching prompt text (hence identical behavior under any `LC_ALL`/language);
- every branch uses `exec`: the wrapper PID becomes the `sudo`/command PID, so exit codes and
  terminal signals belong directly to sudo/the command;
- never retried: your command is never executed twice.

## Password sources (priority order)

1. **Executable regular file in `$SUDO_ASKPASS`**: if set and it is a regular file with execute
   permission (`-f` and `-x`; a directory is rejected), `sudo -A` is used and the secret stays in the
   helper file, never entering this process or the agent context. Caller stdin is preserved.
2. **Environment variable `SUDO_PASS`** (the service process env).
3. **Fixed-path file `~/.config/opencode/sudo.pass`**:
   - must be a **regular file and not a symlink** (FIFOs, directories and symlinks are rejected
     without being opened);
   - mode must be `0600` or `0400` and the file must be readable;
   - the first line holds only the value, read verbatim (no trimming, no parsing), non-empty and
     at most **512 characters**;
   - after the first line only blank or whitespace-only lines are allowed;
   - the path is fixed; **it cannot be relocated via an environment variable**.
4. If none of the above is available it falls back to `sudo -n`, where only sudoers allowlist entries
   can succeed. **No guessing, no interactive prompts.**

Any format/permission violation in the file is treated as "no source" (the reason is printed on
stderr); the wrapper does not try the next thing beyond that fallback.

## Execution behavior

- Before every `sudo` invocation (askpass, password, and `-n` branches), the wrapper captures any
  needed value and **unsets `SUDO_PASS`**, so the secret is absent from sudo's own environment.
- Password source: the value is written to `sudo -S -p ''` through a pipe (process substitution),
  never argv, never a temp file.
- **Stdin caveat**: with a password source, `sudo -S` consumes stdin for the password, so the
  command receives EOF/empty stdin. Piping data into `sudo-run <cmd>` silently gives empty input.
  For commands that need caller stdin, use an executable `SUDO_ASKPASS` helper (the `-A` branch
  preserves caller stdin), or read the data from a file inside the command.

## `--check` output

Structured lines only (never the value of `SUDO_PASS`, the pass file, or any helper content):

- `SUDO_PASS` state (`set (env)` / `not set`);
- `SUDO_ASKPASS` state (`not set` / `executable regular file (preferred)` / `set but not an executable regular file (ignored)`);
- pass file state (`does not exist` / `symlink, rejected` / `not a regular file, rejected` /
  `exists, not readable, mode X` / `exists, mode X`);
- pass source availability (`usable` / `unavailable, reason on stderr`);
- one `id -u` privilege test via the same resolution order (`ok (uid=...)` / `failed (rc=...)`).

## Security constraints (must not be relaxed)

- the password reaches `sudo -S -p ''` via **stdin** only: never argv (invisible to `ps` / `/proc/*/cmdline`),
  never printed, never logged, never written to a temp file.
- `SUDO_PASS` is unset before `sudo` runs, so the secret does not leak through sudo's environment.
- never write the password into the repository, logs, command-line arguments, or `opencode.json`.
- never add commands like `tee` / `systemd-run` / `nft` to the NOPASSWD allowlist.
- `--check` prints only "set/unset, file state/mode, availability" — **never the password value**.

## Related

- If a remote host has a sudo subset configured, use `rsh -s <host> <single command>` (it uses `sudo -n` internally;
  compound commands always exit 2 — use `rsh -f` and write `sudo -n` yourself inside the script). See
  [`ssh.md`](ssh.md#rsh).
- The local sudoers allowlist and its contents are machine-private and do not belong in this repo.