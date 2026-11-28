#!/bin/bash
# Regression tests for omarchy-install-doctor against the local package
# database, with a pacman shim that replays specific states.
# Read-only: nothing here changes the system.
#
# The portable cases run anywhere. Cases for a known real-world setup (ChatGPT
# installed as chatgpt-bin from OpenAI's repo, Fastmail as a Flatpak) run only
# when that setup is present and are skipped otherwise.

set -o pipefail
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DOCTOR="$HERE/../bin/omarchy-install-doctor"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

pass=0 fail=0 skip=0
ok() { echo "ok   $1"; ((pass++)); }
no() { echo "FAIL $1"; ((fail++)); }
skipped() { echo "skip $1"; ((skip++)); }
expect() { if jq -e "$2" "$3" >/dev/null; then ok "$1"; else no "$1"; fi; }

# pacman shim: SHIM_ORPHANS replaces `pacman -Qdtq`; SHIM_HIDE drops a package
# from every local query, as if it weren't installed.
mkdir -p "$TMP/shim"
cat >"$TMP/shim/pacman" <<'EOF'
#!/bin/bash
if [[ $1 == -Qdtq && -n ${SHIM_ORPHANS+x} ]]; then
  [[ -n $SHIM_ORPHANS ]] && printf '%s\n' $SHIM_ORPHANS
  exit 0
fi
if [[ -n $SHIM_HIDE && $1 == -Q* ]]; then
  /usr/bin/pacman "$@" | awk -v hide="$SHIM_HIDE" '
    BEGIN { RS = ""; ORS = "\n\n" }
    $0 ~ "^Name +: " hide "\n" { next }
    { n = split($0, lines, "\n"); out = ""
      for (i = 1; i <= n; i++) if (lines[i] != hide && lines[i] !~ "^" hide " ") out = out lines[i] "\n"
      if (out != "") printf "%s%s", out, (RT == "" ? "" : "\n") }'
  exit 0
fi
exec /usr/bin/pacman "$@"
EOF
chmod +x "$TMP/shim/pacman"

run() { PATH="$TMP/shim:$PATH" "$DOCTOR" --json --offline "$@"; }

# --- Portable cases --------------------------------------------------------

# An installed app replayed as an orphan. Any package with a desktop entry will do.
orphan=$(pacman -Qlq 2>/dev/null | grep -m1 -E '^/usr/share/applications/[^/]+\.desktop$' | xargs -r pacman -Qoq 2>/dev/null | head -1)
if [[ -n $orphan ]]; then
  SHIM_ORPHANS="$orphan" run >"$TMP/orphan.json" || no "doctor runs"
  expect "orphaned app ($orphan) is an error with an --asexplicit fix" \
    ".findings[] | select(.check==\"orphaned-app\" and .severity==\"error\" and .fix==[\"sudo pacman -D --asexplicit $orphan\"])" "$TMP/orphan.json"
else
  skipped "orphaned app (no package with a desktop entry installed)"
fi

# A library-only orphan isn't an app and isn't flagged. Pick any installed
# package with no desktop entry and nothing in /usr/bin.
library=$(pacman -Ql 2>/dev/null | awk '
  { pkg[$1] = 1 }
  $2 ~ /^\/usr\/bin\/[^\/]+$/ || $2 ~ /^\/usr\/share\/applications\/[^\/]+\.desktop$/ { app[$1] = 1 }
  END { for (p in pkg) if (!(p in app)) { print p; exit } }')
if [[ -n $library ]]; then
  SHIM_ORPHANS="$library" run >"$TMP/lib.json"
  expect "library orphan ($library) is not flagged" \
    '[.findings[] | select(.check=="orphaned-app")] | length == 0' "$TMP/lib.json"
else
  skipped "library orphan (no library-only package found)"
fi

# JSONC: comments, // inside strings, trailing commas, user ids merged with
# defaults. bash provides "sh", so a menu entry expecting a package named "sh"
# is a name mismatch on any Arch system.
cat >"$TMP/user-menu.jsonc" <<'EOF'
{
  // comment with "quotes"
  "install.test": {"label":"Test",},
  "install.test.sh": {"label":"Shell // keep", /* inline */ "disabled":"omarchy-pkg-present sh","action":"echo reinstall",},
}
EOF
SHIM_ORPHANS="" INSTALL_DOCTOR_MENU_USER="$TMP/user-menu.jsonc" run >"$TMP/jsonc.json"
expect "user menu entry is parsed, // inside a string survives, provider is matched" \
  '.findings[] | select(.check=="menu-mismatch" and .title=="Shell // keep: installed as bash, but Omarchy'"'"'s menu expects sh")' "$TMP/jsonc.json"
expect "menu breadcrumb uses parent labels" \
  '.findings[] | select(.check=="menu-mismatch" and (.detail[0]=="Menu entry: Install > Test > Shell // keep"))' "$TMP/jsonc.json"

# A pacman.conf with only Omarchy's repos has no third-party repo findings.
awk '/^[[:space:]]*\[/ { keep = ($0 ~ /^\[(options|omarchy|core|extra|multilib)\]/) } keep && !/^[[:space:]]*Include[[:space:]]*=[[:space:]]*\/etc\/pacman\.d\/[^m]/' \
  /etc/pacman.conf >"$TMP/pacman.conf"
SHIM_ORPHANS="" INSTALL_DOCTOR_PACMAN_CONF="$TMP/pacman.conf" run >"$TMP/repos.json"
expect "standard repos only: no third-party repo findings" \
  '[.findings[] | select(.check=="third-party-repo")] | length == 0' "$TMP/repos.json"

# --- Fix flow ---------------------------------------------------------------
# Runs --fix / --fix-ids in a pseudo-terminal with a fake sudo that only
# records commands, and a fake gum whose answers come from FAKE_CHOOSE and
# FAKE_CONFIRM. Nothing privileged runs.

if command -v script >/dev/null && command -v gum >/dev/null; then
  # Like pacman, the fake sudo asks [Y/n] on stdin and only proceeds on y or
  # enter, so a fix loop that feeds commands the wrong input fails here.
  cat >"$TMP/shim/sudo" <<'EOF'
#!/bin/bash
if [[ $1 == pacman && $2 == -R* ]]; then
  read -r -p ":: Do you want to remove these packages? [Y/n] " answer || answer="<eof>"
  printf 'answer=%s\n' "$answer" >>"$SUDO_LOG"
  [[ -z $answer || $answer == [yY]* ]] || exit 1
fi
printf '%s\n' "$*" >>"$SUDO_LOG"
EOF
  cat >"$TMP/shim/gum" <<'EOF'
#!/bin/bash
case $1 in
  choose)
    # Return the value (after the | delimiter) of the options listed in FAKE_CHOOSE (1-based).
    shift; opts=(); for a in "$@"; do [[ $a == -* ]] || opts+=("$a"); done
    for n in $FAKE_CHOOSE; do echo "${opts[$((n - 1))]##*|}"; done ;;
  confirm) [[ $FAKE_CONFIRM == yes ]] ;;
  *) exec /usr/bin/gum "$@" ;;
esac
EOF
  cat >"$TMP/shim/omarchy-shell" <<'EOF'
#!/bin/bash
exit 0
EOF
  chmod +x "$TMP/shim/sudo" "$TMP/shim/gum" "$TMP/shim/omarchy-shell"

  fixrun() { # fixrun <log> <doctor args...>
    local log=$1; shift
    : >"$TMP/sudo.log"
    SUDO_LOG="$TMP/sudo.log" SHIM_ORPHANS="" INSTALL_DOCTOR_MENU_USER="$TMP/user-menu.jsonc" PATH="$TMP/shim:$PATH" \
      script -qec "$(printf '%q ' "$DOCTOR" --offline "$@")" /dev/null <<<"${TYPED:-}" | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' >"$log"
  }
  sh_id="menu-mismatch:bash"

  FAKE_CHOOSE="" FAKE_CONFIRM=yes fixrun "$TMP/fix-none.txt" --fix
  if grep -q "No fixes selected" "$TMP/fix-none.txt" && [[ ! -s $TMP/sudo.log ]]; then
    ok "--fix with nothing ticked runs nothing"; else no "--fix with nothing ticked runs nothing"; fi

  FAKE_CHOOSE="1 2 3 4 5 6 7 8 9" FAKE_CONFIRM=no fixrun "$TMP/fix-declined.txt" --fix
  if grep -q "About to run" "$TMP/fix-declined.txt" && grep -q "Cancelled. Nothing changed." "$TMP/fix-declined.txt" && [[ ! -s $TMP/sudo.log ]]; then
    ok "--fix shows the plan and runs nothing when declined"; else no "--fix shows the plan and runs nothing when declined"; fi

  # The user answers "y" at pacman's prompt; the command must get that from the
  # terminal (regression: it used to read the next fix step instead).
  TYPED="y" FAKE_CONFIRM=yes fixrun "$TMP/fix-ids.txt" --fix-ids "$sh_id,not-a-real:id"
  if grep -qx "answer=y" "$TMP/sudo.log"; then
    ok "fix commands read prompts from the terminal, not from the list of steps"
  else
    no "fix commands read prompts from the terminal, not from the list of steps ($(head -1 "$TMP/sudo.log"))"
  fi
  if grep -qx "pacman -R bash" "$TMP/sudo.log" && [[ $(grep -vc '^answer=' "$TMP/sudo.log") == 1 ]] \
    && grep -q "Already fixed or no longer found: not-a-real:id" "$TMP/fix-ids.txt" \
    && grep -q "✓ Shell // keep" "$TMP/fix-ids.txt" \
    && ! grep -q "^Errors (" "$TMP/fix-ids.txt"; then
    ok "--fix-ids runs only the chosen fix, reports unknown ids, skips the full report"
  else
    no "--fix-ids runs only the chosen fix, reports unknown ids, skips the full report"
  fi

  if "$DOCTOR" --fix-ids 'x;rm -rf ~' >/dev/null 2>&1; then
    no "--fix-ids rejects ids with shell characters"; else ok "--fix-ids rejects ids with shell characters"; fi
else
  skipped "fix flow (needs script and gum)"
fi

expect "every finding has a stable id, label and fixable flag" \
  '[.findings[] | (.id|test("^[a-z-]+:[A-Za-z0-9._+@-]+$")) and (.label|length>0) and (.fixable|type=="boolean")] | all' "$TMP/jsonc.json"

# --- Machine-specific cases ------------------------------------------------

if pacman -Q chatgpt-bin &>/dev/null && [[ -f /etc/pacman.d/openai-chatgpt.conf ]]; then
  SHIM_ORPHANS="" run >"$TMP/real.json"
  expect "ChatGPT name mismatch is an error" \
    '.findings[] | select(.check=="menu-mismatch" and .severity=="error" and (.title|test("chatgpt-bin.*openai-codex-desktop")))' "$TMP/real.json"
  expect "ChatGPT fix: remove, delete repo file, back up and drop Include line, pacman -Sy, reinstall" \
    '.findings[] | select(.check=="menu-mismatch" and (.title|test("chatgpt-bin"))) | .fix as $f
     | ($f[0]=="sudo pacman -R chatgpt-bin") and ($f[1]=="sudo rm /etc/pacman.d/openai-chatgpt.conf")
       and ($f[2]=="sudo cp -a /etc/pacman.conf /etc/pacman.conf.install-doctor.bak")
       and ($f[3]|test("^sudo sed -i .*openai-chatgpt.* /etc/pacman.conf$")) and ($f[4]=="sudo pacman -Sy")
       and ($f[5]|startswith("omarchy-install-ai-chatgpt"))' "$TMP/real.json"

  # The generated sed deletes exactly the Include line, on a copy.
  sed_cmd=$(jq -r '[.findings[] | select(.check=="third-party-repo") | .fix[] | select(startswith("sudo sed"))][0]' "$TMP/real.json")
  cp /etc/pacman.conf "$TMP/pacman-sed.conf"
  local_cmd=$(sed "s| /etc/pacman.conf\$| $TMP/pacman-sed.conf|" <<<"${sed_cmd#sudo }")
  if [[ $local_cmd == *"$TMP/pacman-sed.conf" ]]; then eval "$local_cmd"; fi
  if [[ $(diff /etc/pacman.conf "$TMP/pacman-sed.conf" | grep -c '^[<>]') == 1 ]] && ! grep -q openai-chatgpt "$TMP/pacman-sed.conf"; then
    ok "generated sed removes exactly the Include line"
  else
    no "generated sed removes exactly the Include line"
  fi
  expect "[openai-chatgpt] repo is flagged with chatgpt-bin" \
    '.findings[] | select(.check=="third-party-repo" and (.title|test("openai-chatgpt")) and (.detail|join(" ")|test("chatgpt-bin")))' "$TMP/real.json"

  grep -v 'openai-chatgpt' /etc/pacman.conf >"$TMP/pacman-clean.conf"
  SHIM_ORPHANS="" SHIM_HIDE="chatgpt-bin" INSTALL_DOCTOR_PACMAN_CONF="$TMP/pacman-clean.conf" run >"$TMP/clean.json"
  expect "after the ChatGPT fix: no errors or warnings" '.errors == 0 and .warnings == 0' "$TMP/clean.json"
  if SHIM_ORPHANS="" SHIM_HIDE="chatgpt-bin" INSTALL_DOCTOR_PACMAN_CONF="$TMP/pacman-clean.conf" PATH="$TMP/shim:$PATH" \
    "$DOCTOR" --offline | grep -q '✓ All good'; then ok "after the ChatGPT fix: report says All good"; else no "after the ChatGPT fix: report says All good"; fi
else
  skipped "ChatGPT installed as chatgpt-bin from OpenAI's repo (not present)"
fi

for pkg in claude-desktop visual-studio-code-bin sublime-text-4; do
  if pacman -Q "$pkg" &>/dev/null; then
    SHIM_ORPHANS="" run >"$TMP/names.json"
    expect "$pkg matches the menu and is not flagged" \
      "[.findings[] | select(.severity!=\"info\") | (.title + (.detail|join(\" \")))] | all(test(\"$pkg\")|not)" "$TMP/names.json"
  else
    skipped "$pkg not flagged (not installed)"
  fi
done

if flatpak info com.fastmail.Fastmail &>/dev/null; then
  SHIM_ORPHANS="" run >"$TMP/flatpak.json"
  expect "Fastmail Flatpak is informational" \
    '.findings[] | select(.check=="outside-pacman" and .severity=="info" and (.detail|join(" ")|test("Fastmail")))' "$TMP/flatpak.json"
else
  skipped "Fastmail Flatpak (not installed)"
fi

echo
echo "$pass passed, $fail failed, $skip skipped"
(( fail == 0 ))
