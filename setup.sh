#!/usr/bin/env bash
# FunnelWeb (standalone) one-shot setup.
#
# Installs EVERYTHING across the four ecosystems FunnelWeb touches:
#   pip : patchright, aiohttp, aiofiles, python-magic, openpyxl, jsbeautifier, semgrep
#   pip : the Chromium browser (patchright install chromium)
#   npm : retire   (retire.js — vulnerable JS libs)      << needs sudo/root for -g
#   go  : jsluice  (JS endpoints/secrets)
#   apt : exiftool + libmagic1                           << needs sudo/root
#
# Global npm and apt installs need root. If you're not root and `sudo` exists, this
# script uses it automatically; if you ARE root, it runs directly; if neither, it
# falls back to a user-local npm prefix for retire so it still installs.
#
# Slow steps (semgrep, chromium, jsluice) print a notice and show their output so the
# run never looks hung.
#
# Usage:  ./setup.sh          # install what's missing
#         ./setup.sh --check  # report only, install nothing
set -u
CHECK_ONLY=0; [ "${1:-}" = "--check" ] && CHECK_ONLY=1
ok(){   printf '  \033[32m✓\033[0m %s\n' "$*"; }
miss(){ printf '  \033[31m✗\033[0m %s\n' "$*"; }
warn(){ printf '  \033[33m!\033[0m %s\n' "$*"; }
step(){ printf '\033[36m==>\033[0m %s\n' "$*"; }
have(){ command -v "$1" >/dev/null 2>&1; }

# ---- privilege helper: use sudo only when needed + available ----
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  if have sudo; then SUDO="sudo"; else warn "not root and no sudo — system installs (apt/npm -g) may fail; npm will fall back to a user prefix"; fi
fi

echo "== FunnelWeb setup =="
[ -n "$SUDO" ] && echo "   (using sudo for system installs; you may be prompted for your password)"

# ---- 1. Python venv + pip deps (semgrep is large — can take a few minutes) ----
if [ "$CHECK_ONLY" -eq 0 ]; then
  [ -d .venv ] || python3 -m venv .venv
  # shellcheck disable=SC1091
  . .venv/bin/activate
  step "installing Python deps (patchright, aiohttp, semgrep, ...) — semgrep is big, hang tight"
  pip install --upgrade pip
  if pip install -r requirements.txt; then ok "pip deps installed (incl. semgrep)"; else miss "pip install failed"; fi
  if python -c "import patchright" 2>/dev/null; then
    step "downloading Patchright Chromium (~150 MB, the DEFAULT browser)"
    if patchright install chromium; then ok "patchright chromium installed"; else warn "patchright install chromium failed"; fi
    step "downloading real Chrome (for --stealth / channel=chrome)"
    if patchright install chrome; then ok "patchright chrome installed (--stealth browser)"; else warn "patchright chrome failed — --stealth needs it: patchright install chrome"; fi
    # Browser SYSTEM libraries. The ubuntu24.04 fallback build won't LAUNCH on
    # Debian/Kali without these. NOTE: the 'BEWARE: your OS is not officially
    # supported ... fallback build for ubuntu24.04' warning above is EXPECTED on
    # Debian-family (Kali/Parrot/Debian) and safe to ignore.
    step "installing browser system libraries (sudo — Debian/Kali need these to launch)"
    _pr="$(command -v patchright)"
    if $SUDO "$_pr" install-deps chromium; then ok "browser system deps installed"; \
      else warn "install-deps failed — if the browser won't launch, run: sudo $_pr install-deps chromium"; fi
    # xvfb: lets --stealth run the HEADED browser in an INVISIBLE virtual display
    # (no window / no keyboard-mouse grab). The Python wrapper (pyvirtualdisplay)
    # came in via requirements.txt above; this is the system binary it drives.
    if command -v apt-get >/dev/null 2>&1; then
      step "installing xvfb (invisible display for --stealth's headed browser)"
      $SUDO apt-get install -y xvfb >/dev/null 2>&1 && ok "xvfb installed" \
        || warn "xvfb install failed — --stealth will show a window (or run: sudo apt install xvfb)"
    else
      warn "non-apt system: install xvfb yourself for invisible --stealth (or use --show-browser)"
    fi
  fi
  # semgrep ships via requirements.txt (pip) — confirm it actually landed
  have semgrep && ok "semgrep present" || warn "semgrep missing — run: pip install semgrep"
fi

# ---- 2. system libmagic (needed by python-magic) ----
if ldconfig -p 2>/dev/null | grep -q libmagic || [ -e /usr/lib/libmagic.dylib ]; then ok "libmagic present"
elif [ "$CHECK_ONLY" -eq 0 ]; then
  if have apt-get;  then $SUDO apt-get install -y libmagic1 && ok "libmagic1 installed" || miss "libmagic1 (apt) failed"
  elif have brew;   then brew install libmagic && ok "libmagic installed" || miss "libmagic (brew) failed"
  else miss "libmagic — install manually (apt install libmagic1 / brew install libmagic)"; fi
else miss "libmagic missing"; fi

# ---- 3. retire.js (npm -g — needs root; sudo auto-applied, user-prefix fallback) ----
if have retire; then ok "retire.js present ($(retire --version 2>/dev/null | head -1))"
elif [ "$CHECK_ONLY" -eq 0 ]; then
  if have npm; then
    step "installing retire.js (npm -g)"
    if $SUDO npm install -g retire; then
      ok "retire.js installed (npm -g)"
    else
      warn "global npm install failed — retrying into a user-local prefix (~/.npm-global)"
      mkdir -p "$HOME/.npm-global"
      npm config set prefix "$HOME/.npm-global"
      if npm install -g retire; then
        ok "retire.js installed to ~/.npm-global/bin — ADD THIS TO PATH:"
        echo '       export PATH="$HOME/.npm-global/bin:$PATH"   # add to ~/.bashrc'
      else
        miss "retire.js install failed — try manually: sudo npm install -g retire"
      fi
    fi
  else
    miss "retire.js needs Node/npm — install Node (https://nodejs.org), then: sudo npm install -g retire"
  fi
else miss "retire.js missing (sudo npm install -g retire)"; fi

# ---- 4. jsluice (go — compiles, ~1 min; installs to \$GOPATH/bin, no sudo) ----
if have jsluice; then ok "jsluice present"
elif [ "$CHECK_ONLY" -eq 0 ]; then
  if have go; then
    step "building jsluice (go install — compiles, ~1 min)"
    if go install github.com/BishopFox/jsluice/cmd/jsluice@latest; then
      ok "jsluice installed — ensure \$(go env GOPATH)/bin is on PATH"
    else miss "jsluice (go) failed"; fi
  else miss "jsluice needs Go — install Go, then: go install github.com/BishopFox/jsluice/cmd/jsluice@latest"; fi
else miss "jsluice missing"; fi

# ---- 5. exiftool (apt/brew — needs root for apt) ----
if have exiftool; then ok "exiftool present"
elif [ "$CHECK_ONLY" -eq 0 ]; then
  if have apt-get;  then $SUDO apt-get install -y libimage-exiftool-perl && ok "exiftool installed" || miss "exiftool (apt) failed"
  elif have brew;   then brew install exiftool && ok "exiftool installed" || miss "exiftool (brew) failed"
  else miss "exiftool — install manually (apt install libimage-exiftool-perl / brew install exiftool)"; fi
else miss "exiftool missing"; fi

echo ""
echo ""
echo "TIP: for --stealth (max-stealth) mode you ALSO need real Chrome (separate from chromium):"
echo "       patchright install chrome"
echo "     and a display — on a headless box run FunnelWeb under xvfb:  xvfb-run python FunnelWeb.py ..."
echo ""
echo "Done. Re-run './setup.sh --check' to confirm what's wired up."
echo "Run:  source .venv/bin/activate && python FunnelWeb.py --url https://target"
