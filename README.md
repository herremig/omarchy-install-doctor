# Omarchy Install Doctor

An [Omarchy](https://omarchy.org) shell plugin that checks whether your
installed programs are installed and registered the way Omarchy expects, and
tells you the exact command to fix anything that isn't.

It adds a stethoscope icon to the bar: red when there are errors, dimmed when
everything is fine. Click it for the full report, right-click to fix.

![Install Doctor report in a floating terminal, with the bar icon's tooltip](preview.png)

## What it checks

| # | Check | Severity |
|---|-------|----------|
| 1 | **Menu name mismatches.** An app from the Install menu is installed under a different package name (for example `chatgpt-bin` from a vendor script instead of the menu's `openai-codex-desktop`). The menu shows it as not installed, and installing from the menu fails with a pacman conflict. | Error when the packages conflict, otherwise warning |
| 2 | **Third-party pacman repos.** Any repo besides `[omarchy]`, `[core]`, `[extra]` and `[multilib]`, in `/etc/pacman.conf` or a file it includes, with the installed packages that come from it. | Warning |
| 3 | **Orphaned apps.** Real applications (with a desktop entry or a program in `/usr/bin`) marked as dependencies that nothing requires. `omarchy update` removes orphans without asking, so the next update would uninstall them. | Error |
| 4 | **Installs outside pacman.** Flatpaks, AppImages, unowned files in `/opt`, `/usr/local/bin` and `~/.local/bin`, and global npm, pipx, uv and cargo installs. `omarchy update` doesn't update these. | Info |
| 5 | **Extras.** Explicitly installed packages that aren't in Omarchy's package lists, install scripts, menu or `[omarchy]` repo. | Info |

The app list is read from Omarchy's own menu definition
(`$OMARCHY_PATH/default/omarchy/omarchy-menu.jsonc`, merged with your
`~/.config/omarchy/extensions/omarchy-menu.jsonc`). Nothing is hardcoded.

## Install

```bash
omarchy plugin add https://github.com/herremig/omarchy-install-doctor --enable
```

Requires Omarchy 4.5 or later. It uses `pacman`, `pacman-conf`, `jq` and
`awk`, plus `gum` and `yay` when available. All of these ship with Omarchy.

### Optional: terminal command and menu entries

To run the doctor as `omarchy-install-doctor` from any terminal:

```bash
ln -sfn ~/.config/omarchy/plugins/herremig.install-doctor/bin/omarchy-install-doctor ~/.local/bin/omarchy-install-doctor
```

To add **Update > Install Doctor** to the Omarchy menu, add these lines inside
the braces of `~/.config/omarchy/extensions/omarchy-menu.jsonc`:

```jsonc
"update.doctor": {"icon":"󰓙","label":"Install Doctor","description":"Check apps are installed the way Omarchy expects"},
"update.doctor.report": {"icon":"󰓙","label":"Report","action":"omarchy-launch-floating-terminal-with-presentation \"$HOME/.config/omarchy/plugins/herremig.install-doctor/bin/omarchy-install-doctor\""},
"update.doctor.fix": {"icon":"","label":"Fix","description":"Asks before each change","action":"omarchy-launch-floating-terminal-with-presentation \"$HOME/.config/omarchy/plugins/herremig.install-doctor/bin/omarchy-install-doctor --fix\""},
```

## Usage

```
omarchy-install-doctor            # read-only report, grouped by severity
omarchy-install-doctor --fix      # report, then offer each fix and ask before applying it
omarchy-install-doctor --json     # machine-readable output (used by the bar widget)
omarchy-install-doctor --offline  # skip AUR lookups
```

The report is **read-only**. `--fix` shows each fix's commands and asks before
running them (with `gum confirm`). Fixes that need root use `sudo` in your
terminal, and steps already done by an earlier fix are skipped. Before editing
`/etc/pacman.conf`, it saves a backup to `/etc/pacman.conf.install-doctor.bak`.

## Bar widget

The widget runs `omarchy-install-doctor --json --offline` at startup and every
6 hours. In offline mode it only reads local pacman databases and makes no
network requests. Settings (in the bar's widget settings):

| Key | Default | Meaning |
|-----|---------|---------|
| `refreshIntervalMin` | `360` | Minutes between checks (15 to 1440) |
| `hideWhenHealthy` | `false` | Hide the icon when there are no errors or warnings |

After `--fix`, the widget refreshes over IPC:
`omarchy-shell herremig.install-doctor refresh`.

The full report (a click, or the command without `--offline`) also asks the
AUR, through `yay -Si --aur`, for the details of menu packages that aren't in
your sync databases.

## Tests

```bash
bash tests/run.sh
```

The tests are read-only. They run the doctor against the local package
database, using a `pacman` shim to replay specific states: an orphaned app, a
vendor repo, and a system with nothing wrong.

## Uninstall

```bash
omarchy plugin remove herremig.install-doctor
rm -f ~/.local/bin/omarchy-install-doctor   # if you added the command
```

If you added the menu entries, also delete the `update.doctor*` lines from
`~/.config/omarchy/extensions/omarchy-menu.jsonc`.

## License

[MIT](LICENSE)
