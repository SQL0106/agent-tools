# sudo-run

Single entry point for commands that need privileges. Why it exists: once opencode runs as a service (`opencode serve --service`, PPID 1)
its process env has no `SUDO_PASS`, so the old
`echo "$SUDO_PASS" | sudo -S -p '' <cmd>` always fails in agent sessions with an empty password.

**Source**: `bin/sudo-run` (symlinked to `~/.local/bin/sudo-run` after install).

## Usage

```sh
sudo-run --help
sudo-run --check                 # diagnose the source and one privilege test; runs no command of yours
sudo-run <command> [args...]     # execute
```

Exit codes:

- the command's own exit code is passed through unchanged (`systemctl`'s 3, `apt`'s 100, etc.);
- if no source is available and the command is not on the `sudo -n` allowlist, sudo itself errors out, rc≠0;
- success/failure is judged **by rc only**, never by matching prompt text (hence identical behavior under any `LC_ALL`/language);
- never retried: your command is never executed twice.

## Password sources (exactly two, structured)

1. Environment variable `SUDO_PASS` (the service process env);
2. The fixed-path file `~/.config/opencode/sudo.pass`:
   - mode must be `0600` or `0400`;
   - a single line holding only the value, read verbatim (no trimming, no parsing); after the first line only blank or whitespace-only lines are allowed;
   - the path is fixed; **it cannot be relocated via an environment variable**.

Also: if an executable `$SUDO_ASKPASS` is set, `sudo -A` is preferred (the password stays in the helper file and never enters the agent context).

When neither source is available it falls back to `sudo -n`, where only sudoers allowlist entries can succeed. **No guessing, no interactive prompts.**

## Security constraints (must not be relaxed)

- the password reaches `sudo -S -p ''` via **stdin** only: never argv (invisible to `ps` / `/proc/*/cmdline`),
  never printed, never logged, never written to a temp file.
- never write the password into the repository, logs, command-line arguments, or `opencode.json`.
- never add commands like `tee` / `systemd-run` / `nft` to the NOPASSWD allowlist.
- `--check` prints only "set/unset, mode, availability" — **never the password value**.

## Related

- If a remote host has a sudo subset configured, use `rsh -s <host> <single command>` (it uses `sudo -n` internally;
  compound commands always exit 2 — use `rsh -f` and write `sudo -n` yourself inside the script). See
  [`ssh.md`](ssh.md#rsh).
- The local sudoers allowlist and its contents are machine-private and do not belong in this repo.