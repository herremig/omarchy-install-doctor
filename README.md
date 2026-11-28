# Omarchy Install Doctor

An [Omarchy](https://omarchy.org) shell plugin that checks whether your
installed programs are installed and registered the way Omarchy expects, and
tells you the exact command to fix anything that isn't.

It adds a stethoscope icon to the bar: red when there are errors, dimmed when
everything is fine. Click it to open the panel: every finding grouped by
severity, with a checkbox on the ones it can fix. Tick what you want and press
**Fix selected**. A terminal opens with the exact commands and runs nothing
until you confirm.

![The Install Doctor panel open from the bar, next to the terminal plan that Fix selected opens](preview.png)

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
omarchy-install-doctor                  # read-only report, one card per finding
omarchy-install-doctor --fix            # report, then a checklist of fixes to apply
omarchy-install-doctor --fix-ids <ids>  # apply only these findings (what the panel runs)
omarchy-install-doctor --json           # machine-readable output (used by the bar widget)
omarchy-install-doctor --offline        # skip AUR lookups
```

The report is **read-only**. Each finding is a card colored by severity (red
for errors, yellow for warnings, blue for info) with what's wrong, why it
matters, and the exact fix.

`--fix` ends with a checklist (`gum choose`) of every fixable finding, all
ticked to start. Untick with **x**, then press **enter**. Next comes one plan
with every command that will run, in order, with repeats marked. You confirm
once (the default is **No**). Each fix then runs, and you get a results card
and a fresh check showing what's still open.

Fixes that need root use `sudo` in that terminal, so it asks for your password
there. A step already done by an earlier fix isn't run twice, and if a step
fails, the rest of that fix is skipped. Before editing `/etc/pacman.conf`, the
fix saves a backup to `/etc/pacman.conf.install-doctor.bak`.

Each finding has a stable id (for example `menu-mismatch:chatgpt-bin` or
`third-party-repo:openai-chatgpt`), listed by `--json`. `--fix-ids` takes a
comma-separated list of them, skips the full report, and goes straight to the
plan and the confirmation.

## Bar widget and panel

- **Icon:** red when there are errors, dimmed when all is well. The tooltip
  shows the counts.
- **Click:** opens the panel. It has a header with error, warning and info
  counts and when the check last ran, plus a button to check again. Findings
  are grouped under Errors, Warnings and Info, each with a colored stripe.
  Click a row to expand its details and fix commands. Click a checkbox to
  include or leave out that fix. The footer has **Full report** and
  **Fix N selected**, which opens a terminal running `--fix-ids` with your
  selection. **Enter** also fixes the selection, and **Esc** closes the panel.
- **Right-click:** opens the full report in a terminal.

When nothing is wrong, the panel says so. Info items are still listed, since
they're for your awareness, but there's nothing to fix:

<img src="docs/panel-healthy.png" alt="The Install Doctor panel on a healthy system: All good, 0 errors, 0 warnings, and three info items" width="400">

The widget runs `omarchy-install-doctor --json --offline` at startup, every
6 hours, and each time the panel opens. In offline mode it only reads local
pacman databases and makes no network requests. Settings (in the bar's widget
settings):

| Key | Default | Meaning |
|-----|---------|---------|
| `refreshIntervalMin` | `360` | Minutes between checks (15 to 1440) |
| `hideWhenHealthy` | `false` | Hide the icon when there are no errors or warnings |

After a fix, the widget refreshes over IPC. The panel can also be driven from
the command line or keybindings:
`omarchy-shell herremig.install-doctor open|close|toggle|refresh`.

The full report (a click, or the command without `--offline`) also asks the
AUR, through `yay -Si --aur`, for the details of menu packages that aren't in
your sync databases.

## Tests

```bash
bash tests/run.sh
```

The tests are read-only. They run the doctor against the local package
database, using a `pacman` shim to replay specific states: an orphaned app, a
vendor repo, and a system with nothing wrong. The fix-flow tests run `--fix`
and `--fix-ids` in a pseudo-terminal with a fake `sudo` that only records
commands.

## Uninstall

```bash
omarchy plugin remove herremig.install-doctor
rm -f ~/.local/bin/omarchy-install-doctor   # if you added the command
```

If you added the menu entries, also delete the `update.doctor*` lines from
`~/.config/omarchy/extensions/omarchy-menu.jsonc`.

## License

[MIT](LICENSE)
