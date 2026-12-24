#!/usr/bin/env bash
# ============================================================
# Pencraft vs Grammarly — Full REA + Functional Test + Comparison
# Lane: AWS Build Box (Linux, m7i.2xlarge)
# REA: 7.2.0 (rea-agents npm)
# Output: /root/builds/pencraft-grammarly-reap/output/
# ============================================================
set -uo pipefail
cd /root/builds/pencraft-grammarly-reap 2>/dev/null || { mkdir -p /root/builds/pencraft-grammarly-reap && cd /root/builds/pencraft-grammarly-reap; }
OUT=output
mkdir -p "$OUT/evidence" "$OUT/screenshots" "$OUT/reports"
LOG="$OUT/lane.log"
exec > >(tee -a "$LOG") 2>&1

echo "=== REAP LANE START: $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="

# ---------- 1. SETUP ----------
echo "--- [1] Installing tools ---"
export PATH="/root/.bun/bin:/usr/local/bin:$PATH"
# Node.js (REA 7.2.0 requires >=22.23.4)
if ! command -v node &>/dev/null || [[ $(node -v) < v22 ]]; then
  curl -fsSL https://bun.sh/install | bash
  export PATH="/root/.bun/bin:$PATH"
fi
echo "Node: $(node -v 2>/dev/null || echo MISSING)"
# Wine (for running .exe desktop apps)
if ! command -v wine &>/dev/null; then
  apt-get update -qq && apt-get install -y -qq wine wine64 xvfb x11-apps xdotool scrot xvfb-run 2>/dev/null || \
  (dnf install -y wine wine-x86_64 xorg-x11-apps xdotool scrot 2>/dev/null)
fi
echo "Wine: $(wine --version 2>/dev/null || echo MISSING)"
# Chrome/Chromium (for extension loading)
if ! command -v google-chrome-stable &>/dev/null && ! command -v chromium-browser &>/dev/null && ! command -v chromium &>/dev/null; then
  apt-get install -y -qq chromium-browser 2>/dev/null || apt-get install -y -qq chromium 2>/dev/null
fi
CHROME=$(command -v google-chrome-stable 2>/dev/null || command -v chromium-browser 2>/dev/null || command -v chromium 2>/dev/null || echo "")
echo "Chrome: $CHROME"
# REA
echo "--- Installing REA 7.2.0 ---"
npx -y rea-agents@7.2.0 --version 2>&1 | head -3
echo "REA version: $(npx -y rea-agents@7.2.0 --version 2>&1 | head -1)"

# ---------- 2. DOWNLOAD ARTIFACTS ----------
echo "--- [2] Downloading artifacts ---"
DL="$OUT/downloads"
mkdir -p "$DL"

# Pencraft (open source: Habiff/pencraft)
PEN_DESKTOP="https://github.com/Habiff/pencraft/releases/latest/download/Pencraft-Setup.exe"
PEN_CHROME="https://github.com/Habiff/pencraft/releases/latest/download/Pencraft-Extension.zip"
PEN_FIREFOX="https://github.com/Habiff/pencraft/releases/latest/download/Pencraft-Extension-Firefox.zip"

# Grammarly
GRAM_DESKTOP="https://downloads.grammarly.com/windows/GrammarlyInstaller.exe"
GRAM_CHROME="https://clients2.google.com/service/update2/crx?response=redirect&accept=application/x-chrome-extension&id=kbfnbcaeplbcioakkpcpgfkobkghlhen&platform=linux"
GRAM_FIREFOX="https://download.mozilla.org/?product=firefox-release-latest&os=linux64&lang=en-US"  # AMO XPI
GRAM_FIREFOX_AMO="https://addons.mozilla.org/firefox/downloads/file/3564196/grammarly_1-8.941.0.xpi"

dl() {
  local url="$1" file="$2"
  if [ -f "$DL/$file" ] && [ -s "$DL/$file" ]; then
    echo "  SKIP $file ($(du -sh "$DL/$file" | cut -f1))"
  else
    echo "  DL $file <- $url"
    curl -sSL --max-time 120 -A "Mozilla/5.0" -o "$DL/$file" "$url" 2>&1 | tail -3
    if [ -s "$DL/$file" ]; then echo "  OK $file ($(du -sh "$DL/$file" | cut -f1))"; else echo "  FAIL $file"; fi
  fi
}

echo "=== Pencraft ==="
dl "$PEN_DESKTOP" "pencraft-setup.exe"
dl "$PEN_CHROME" "pencraft-chrome-ext.zip"
dl "$PEN_FIREFOX" "pencraft-firefox-ext.zip"

echo "=== Grammarly ==="
dl "$GRAM_DESKTOP" "grammarly-installer.exe"
dl "$GRAM_CHROME" "grammarly-chrome-ext.crx"
dl "$GRAM_FIREFOX_AMO" "grammarly-firefox-ext.xpi"

# Extract Pencraft Chrome/Firefox extensions
echo "--- Extracting extensions ---"
if [ -f "$DL/pencraft-chrome-ext.zip" ]; then
  mkdir -p "$DL/pencraft-chrome" && unzip -o "$DL/pencraft-chrome-ext.zip" -d "$DL/pencraft-chrome" 2>&1 | tail -5
fi
if [ -f "$DL/pencraft-firefox-ext.zip" ]; then
  mkdir -p "$DL/pencraft-firefox" && unzip -o "$DL/pencraft-firefox-ext.zip" -d "$DL/pencraft-firefox" 2>&1 | tail -5
fi
if [ -f "$DL/grammarly-firefox-ext.xpi" ]; then
  mkdir -p "$DL/grammarly-firefox" && unzip -o "$DL/grammarly-firefox-ext.xpi" -d "$DL/grammarly-firefox" 2>&1 | tail -5
fi
# CRX is a ZIP with a 4-byte header
if [ -f "$DL/grammarly-chrome-ext.crx" ]; then
  mkdir -p "$DL/grammarly-chrome"
  tail -c +5 "$DL/grammarly-chrome-ext.crx" > "$DL/grammarly-chrome.crx-body.zip" 2>/dev/null
  unzip -o "$DL/grammarly-chrome.crx-body.zip" -d "$DL/grammarly-chrome" 2>&1 | tail -5
fi
echo "--- Extracted. File tree: ---"
find "$DL/pencraft-chrome" "$DL/pencraft-firefox" "$DL/grammarly-chrome" "$DL/grammarly-firefox" -maxdepth 2 2>/dev/null | head -60

# ---------- 3. EXTRACT ELECTRON APPS ----------
echo "--- [3] Extracting Electron apps ---"
# Pencraft desktop
if [ -f "$DL/pencraft-setup.exe" ]; then
  mkdir -p "$DL/pencraft-desktop"
  # NSIS installer: extract with wine + 7z
  wine "$DL/pencraft-setup.exe" /S /D="$DL/pencraft-desktop" 2>&1 | tail -5
  # Also try 7z extraction
  if ! find "$DL/pencraft-desktop" -name "app.asar" 2>/dev/null | grep -q .; then
    7z x -o"$DL/pencraft-desktop-7z" "$DL/pencraft-setup.exe" -y 2>&1 | tail -5
  fi
  ASAR=$(find "$DL/pencraft-desktop" "$DL/pencraft-desktop-7z" -name "app.asar" 2>/dev/null | head -1)
  echo "Pencraft asar: $ASAR"
  if [ -n "$ASAR" ] && [ -f "$ASAR" ]; then
    mkdir -p "$DL/pencraft-asar-extracted"
    npx -y @electron/asar extract "$ASAR" "$DL/pencraft-asar-extracted" 2>&1 | tail -5
    echo "Pencraft asar extracted: $(du -sh "$DL/pencraft-asar-extracted" | cut -f1)"
  fi
fi
# Grammarly desktop
if [ -f "$DL/grammarly-installer.exe" ]; then
  mkdir -p "$DL/grammarly-desktop"
  wine "$DL/grammarly-installer.exe" /S /D="$DL/grammarly-desktop" 2>&1 | tail -5
  if ! find "$DL/grammarly-desktop" -name "app.asar" 2>/dev/null | grep -q .; then
    7z x -o"$DL/grammarly-desktop-7z" "$DL/grammarly-installer.exe" -y 2>&1 | tail -5
  fi
  ASAR=$(find "$DL/grammarly-desktop" "$DL/grammarly-desktop-7z" -name "app.asar" 2>/dev/null | head -1)
  echo "Grammarly asar: $ASAR"
  if [ -n "$ASAR" ] && [ -f "$ASAR" ]; then
    mkdir -p "$DL/grammarly-asar-extracted"
    npx -y @electron/asar extract "$ASAR" "$DL/grammarly-asar-extracted" 2>&1 | tail -5
    echo "Grammarly asar extracted: $(du -sh "$DL/grammarly-asar-extracted" | cut -f1)"
  fi
fi

# ---------- 4. REA: GRAMMARLY (FULL DEEP RIP) ----------
echo "--- [4] REA: Grammarly ---"
REA="npx -y rea-agents@7.2.0"

# 4a. Grammarly desktop (Electron/JS)
GRAM_ASR_DIR="$DL/grammarly-asar-extracted"
GRAM_ASR7Z="$DL/grammarly-desktop-7z"
if [ -d "$GRAM_ASR_DIR" ] && [ "$(ls -A "$GRAM_ASR_DIR" 2>/dev/null)" ]; then
  $REA analyze-javascript-application "$GRAM_ASR_DIR" --json > "$OUT/evidence/grammarly-desktop-js.json" 2>&1
  echo "Grammarly desktop JS analysis: $(du -sh "$OUT/evidence/grammarly-desktop-js.json" | cut -f1)"
elif [ -d "$GRAM_ASR7Z" ] && [ -f "$GRAM_ASR7Z/app.asar" ]; then
  $REA analyze-javascript-application "$GRAM_ASR7Z" --json > "$OUT/evidence/grammarly-desktop-js.json" 2>&1
  echo "Grammarly desktop JS (7z): $(du -sh "$OUT/evidence/grammarly-desktop-js.json" | cut -f1)"
else
  echo "WARN: No Grammarly asar found, trying PE"
  PE=$(find "$DL/grammarly-desktop" "$DL/grammarly-desktop-7z" -name "*.exe" 2>/dev/null | head -1)
  if [ -n "$PE" ] && [ -f "$PE" ]; then
    $REA inspect-pe-resources "$PE" --json > "$OUT/evidence/grammarly-desktop-pe.json" 2>&1
    echo "Grammarly PE: $PE ($(du -sh "$PE" | cut -f1))"
  fi
fi

# 4b. Grammarly Chrome extension
GRAM_CHROME_DIR="$DL/grammarly-chrome"
if [ -d "$GRAM_CHROME_DIR" ] && [ "$(ls -A "$GRAM_CHROME_DIR" 2>/dev/null)" ]; then
  $REA analyze-javascript-application "$GRAM_CHROME_DIR" --json > "$OUT/evidence/grammarly-chrome-js.json" 2>&1
  echo "Grammarly Chrome JS: $(du -sh "$OUT/evidence/grammarly-chrome-js.json" | cut -f1)"
  # Manifest analysis
  if [ -f "$GRAM_CHROME_DIR/manifest.json" ]; then
    cp "$GRAM_CHROME_DIR/manifest.json" "$OUT/evidence/grammarly-chrome-manifest.json"
    echo "Grammarly Chrome manifest saved"
  fi
fi

# 4c. Grammarly Firefox extension
GRAM_FF_DIR="$DL/grammarly-firefox"
if [ -d "$GRAM_FF_DIR" ] && [ "$(ls -A "$GRAM_FF_DIR" 2>/dev/null)" ]; then
  $REA analyze-javascript-application "$GRAM_FF_DIR" --json > "$OUT/evidence/grammarly-firefox-js.json" 2>&1
  echo "Grammarly Firefox JS: $(du -sh "$OUT/evidence/grammarly-firefox-js.json" | cut -f1)"
  if [ -f "$GRAM_FF_DIR/manifest.json" ]; then
    cp "$GRAM_FF_DIR/manifest.json" "$OUT/evidence/grammarly-firefox-manifest.json"
  fi
fi

# 4d. Grammarly PE analysis (if we have the inner binary)
GRAM_PE=$(find "$DL/grammarly-desktop" "$DL/grammarly-desktop-7z" -name "*.exe" 2>/dev/null | head -1)
if [ -n "$GRAM_PE" ] && [ -f "$GRAM_PE" ]; then
  $REA inspect-pe-resources "$GRAM_PE" --json > "$OUT/evidence/grammarly-pe-resources.json" 2>&1
  echo "Grammarly PE resources: $(du -sh "$OUT/evidence/grammarly-pe-resources.json" | cut -f1)"
  # Fuses
  if [ -f "$DL/grammarly-installer.exe" ]; then
    $REA inspect-electron-fuses "$DL/grammarly-installer.exe" --json > "$OUT/evidence/grammarly-fuses.json" 2>&1
  fi
fi

# 4e. Full string/endpoint extraction from Grammarly JS
echo "--- Grammarly endpoint/data-flow extraction ---"
GRAM_JS_ALL=$(find "$GRAM_ASR_DIR" "$GRAM_ASR7Z" "$GRAM_CHROME_DIR" "$GRAM_FF_DIR" -name "*.js" 2>/dev/null | head -200)
if [ -n "$GRAM_JS_ALL" ]; then
  # API endpoints
  grep -rhoE 'https?://[a-zA-Z0-9._/-]+' $GRAM_JS_ALL 2>/dev/null | sort -u > "$OUT/evidence/grammarly-endpoints.txt"
  echo "Grammarly endpoints: $(wc -l < "$OUT/evidence/grammarly-endpoints.txt")"
  # Storage keys
  grep -rhoE '"(storage|localStorage|sessionStorage)[^"]*"|storage\.(get|set|remove)\("[^"]+"' $GRAM_JS_ALL 2>/dev/null | sort -u > "$OUT/evidence/grammarly-storage-refs.txt"
  # DOM access patterns
  grep -rhoE 'document\.(querySelector|getElementById|getElementsByClassName|createElement|addEventListener)[^)]*\)' $GRAM_JS_ALL 2>/dev/null | sort -u > "$OUT/evidence/grammarly-dom-access.txt"
  # Permission/feature strings
  grep -rhoE '"(unlimitedStorage|tabs|activeTab|history|downloads|contextMenus|notifications|clipboardRead|clipboardWrite|webRequest|webRequestAuthProvider|scripting|storage|identity|offlineControl|declarativeNetRequest|optionalHostPermissions|host_permissions)"' $GRAM_JS_ALL 2>/dev/null | sort -u > "$OUT/evidence/grammarly-permissions.txt"
  echo "Grammarly DOM patterns: $(wc -l < "$OUT/evidence/grammarly-dom-access.txt")"
fi

# 4f. Grammarly feature inventory (from JS strings + source)
echo "--- Grammarly feature inventory ---"
{
  echo "=== GRAMMARLY FEATURE INVENTORY ==="
  echo "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo ""
  echo "## Desktop App (Electron)"
  echo "Binary: ${GRAM_PE:-NOT FOUND}"
  echo "Asar: $(ls -la "$GRAM_ASR_DIR" 2>/dev/null | head -20)"
  echo ""
  echo "## Chrome Extension"
  if [ -f "$GRAM_CHROME_DIR/manifest.json" ]; then
    echo "Permissions: $(cat "$GRAM_CHROME_DIR/manifest.json" | python3 -c "import json,sys; m=json.load(sys.stdin); print(', '.join(m.get('permissions',[])))" 2>/dev/null)"
    echo "Host permissions: $(cat "$GRAM_CHROME_DIR/manifest.json" | python3 -c "import json,sys; m=json.load(sys.stdin); print(', '.join(m.get('host_permissions',[])))" 2>/dev/null)"
    echo "Content scripts: $(cat "$GRAM_CHROME_DIR/manifest.json" | python3 -c "import json,sys; m=json.load(sys.stdin); [print(f'  - {cs.get(\"matches\",[])} -> {cs.get(\"js\",[])}') for cs in m.get('content_scripts',[])]" 2>/dev/null)"
    echo "Background: $(cat "$GRAM_CHROME_DIR/manifest.json" | python3 -c "import json,sys; m=json.load(sys.stdin); print(m.get('background',{}).get('service_worker','N/A') or m.get('background',{}).get('scripts',['N/A']))" 2>/dev/null)"
  fi
  echo ""
  echo "## Firefox Extension"
  if [ -f "$GRAM_FF_DIR/manifest.json" ]; then
    echo "Permissions: $(cat "$GRAM_FF_DIR/manifest.json" | python3 -c "import json,sys; m=json.load(sys.stdin); print(', '.join(m.get('permissions',[])))" 2>/dev/null)"
    echo "Host permissions: $(cat "$GRAM_FF_DIR/manifest.json" | python3 -c "import json,sys; m=json.load(sys.stdin); print(', '.join(m.get('host_permissions',[])))" 2>/dev/null)"
    echo "Content scripts: $(cat "$GRAM_FF_DIR/manifest.json" | python3 -c "import json,sys; m=json.load(sys.stdin); [print(f'  - {cs.get(\"matches\",[])} -> {cs.get(\"js\",[])}') for cs in m.get('content_scripts',[])]" 2>/dev/null)"
  fi
  echo ""
  echo "## API Endpoints (sample)"
  head -50 "$OUT/evidence/grammarly-endpoints.txt" 2>/dev/null
  echo ""
  echo "## Storage References (sample)"
  head -30 "$OUT/evidence/grammarly-storage-refs.txt" 2>/dev/null
  echo ""
  echo "## DOM Access Patterns (sample)"
  head -30 "$OUT/evidence/grammarly-dom-access.txt" 2>/dev/null
} > "$OUT/reports/grammarly-inventory.md"
echo "Grammarly inventory: $(wc -l < "$OUT/reports/grammarly-inventory.md") lines"

# ---------- 5. REA: PENCRAFT (FULL) ----------
echo "--- [5] REA: Pencraft ---"
# 5a. Pencraft desktop (Electron)
PEN_ASR_DIR="$DL/pencraft-asar-extracted"
PEN_ASR7Z="$DL/pencraft-desktop-7z"
if [ -d "$PEN_ASR_DIR" ] && [ "$(ls -A "$PEN_ASR_DIR" 2>/dev/null)" ]; then
  $REA analyze-javascript-application "$PEN_ASR_DIR" --json > "$OUT/evidence/pencraft-desktop-js.json" 2>&1
  echo "Pencraft desktop JS: $(du -sh "$OUT/evidence/pencraft-desktop-js.json" | cut -f1)"
fi
PEN_PE=$(find "$DL/pencraft-desktop" "$DL/pencraft-desktop-7z" -name "*.exe" 2>/dev/null | head -1)
if [ -n "$PEN_PE" ] && [ -f "$PEN_PE" ]; then
  $REA inspect-pe-resources "$PEN_PE" --json > "$OUT/evidence/pencraft-pe-resources.json" 2>&1
  echo "Pencraft PE: $(du -sh "$OUT/evidence/pencraft-pe-resources.json" | cut -f1)"
fi

# 5b. Pencraft Chrome extension
PEN_CHROME_DIR="$DL/pencraft-chrome"
if [ -d "$PEN_CHROME_DIR" ] && [ "$(ls -A "$PEN_CHROME_DIR" 2>/dev/null)" ]; then
  $REA analyze-javascript-application "$PEN_CHROME_DIR" --json > "$OUT/evidence/pencraft-chrome-js.json" 2>&1
  echo "Pencraft Chrome JS: $(du -sh "$OUT/evidence/pencraft-chrome-js.json" | cut -f1)"
  if [ -f "$PEN_CHROME_DIR/manifest.json" ]; then
    cp "$PEN_CHROME_DIR/manifest.json" "$OUT/evidence/pencraft-chrome-manifest.json"
  fi
fi

# 5c. Pencraft Firefox extension
PEN_FF_DIR="$DL/pencraft-firefox"
if [ -d "$PEN_FF_DIR" ] && [ "$(ls -A "$PEN_FF_DIR" 2>/dev/null)" ]; then
  $REA analyze-javascript-application "$PEN_FF_DIR" --json > "$OUT/evidence/pencraft-firefox-js.json" 2>&1
  echo "Pencraft Firefox JS: $(du -sh "$OUT/evidence/pencraft-firefox-js.json" | cut -f1)"
  if [ -f "$PEN_FF_DIR/manifest.json" ]; then
    cp "$PEN_FF_DIR/manifest.json" "$OUT/evidence/pencraft-firefox-manifest.json"
  fi
fi

# 5d. Pencraft source analysis (open source!)
echo "--- Pencraft source analysis ---"
# Clone from GitHub (public)
git clone --depth 1 https://github.com/Habiff/pencraft.git "$DL/pencraft-source" 2>&1 | tail -3
if [ -d "$DL/pencraft-source" ]; then
  echo "Pencraft source cloned"
  # File tree
  find "$DL/pencraft-source" -type f \( -name "*.ts" -o -name "*.tsx" -o -name "*.js" -o -name "*.json" \) | grep -v node_modules | head -200 > "$OUT/evidence/pencraft-source-files.txt"
  echo "Pencraft source files: $(wc -l < "$OUT/evidence/pencraft-source-files.txt")"
  # Line count
  find "$DL/pencraft-source" -type f \( -name "*.ts" -o -name "*.tsx" -o -name "*.js" \) | grep -v node_modules | xargs wc -l 2>/dev/null | tail -1 > "$OUT/evidence/pencraft-source-lc.txt"
  # Key configs
  for f in package.json electron-builder.yml vite.config.ts extension/manifest.json extension/manifest.firefox.json; do
    if [ -f "$DL/pencraft-source/$f" ]; then
      cp "$DL/pencraft-source/$f" "$OUT/evidence/pencraft-source-$(basename "$f")"
    fi
  done
  # Desktop package.json
  if [ -f "$DL/pencraft-source/desktop/package.json" ]; then
    cp "$DL/pencraft-source/desktop/package.json" "$OUT/evidence/pencraft-source-desktop-pkg.json"
  fi
fi

# ---------- 6. PENCRAFT FUNCTIONAL TEST ----------
echo "--- [6] Pencraft functional test ---"
# Use Wine to run the Electron app
if [ -f "$DL/pencraft-setup.exe" ] && command -v wine &>/dev/null; then
  echo "Installing Pencraft via Wine..."
  export WINEPREFIX=/root/.wine-pencraft
  wine "$DL/pencraft-setup.exe" /S 2>&1 | tail -10
  sleep 5
  # Find the installed binary
  PEN_BIN=$(find /root/.wine-pencraft -name "pencraft.exe" -o -name "Pencraft.exe" 2>/dev/null | head -1)
  if [ -z "$PEN_BIN" ]; then
    PEN_BIN=$(find /root/.wine-pencraft -name "*.exe" 2>/dev/null | grep -i pencraft | head -1)
  fi
  echo "Pencraft binary: $PEN_BIN"
  if [ -n "$PEN_BIN" ]; then
    # Run with Xvfb
    Xvfb :99 -screen 0 1920x1080x24 &
    export DISPLAY=:99
    sleep 2
    wine "$PEN_BIN" &
    PEN_PID=$!
    sleep 10
    # Screenshot
    scrot "$OUT/screenshots/pencraft-launch.png" 2>/dev/null || xwd -root -display :99 | convert xwd:- png:"$OUT/screenshots/pencraft-launch.png" 2>/dev/null
    echo "Screenshot: $(ls -la "$OUT/screenshots/pencraft-launch.png" 2>/dev/null)"
    # Let it run and take more screenshots
    sleep 5
    scrot "$OUT/screenshots/pencraft-idle.png" 2>/dev/null
    kill $PEN_PID 2>/dev/null
    echo "Pencraft app test: COMPLETED"
  else
    echo "Pencraft binary not found after install"
  fi
  kill %1 2>/dev/null  # kill Xvfb
fi

# Chrome extension functional test (headless)
if [ -n "$CHROME" ] && [ -d "$PEN_CHROME_DIR" ] && [ -f "$PEN_CHROME_DIR/manifest.json" ]; then
  echo "Chrome extension test (headless)..."
  # Create a test page
  cat > /tmp/pencraft-test.html << 'HTMLEOF'
<!DOCTYPE html>
<html><head><title>Pencraft Test</title></head>
<body>
<h1>Pencraft Functional Test</h1>
<p>Ths is a test paragrapth with several erors: teh, recieve, seperate, occassion.</p>
<textarea id="test-field" rows="10" cols="80">Ths is a test paragrapth with several erors: teh, recieve, seperate, occassion. This sentence has a grammatical eror. I no longer go there anymore.</textarea>
<script>
document.getElementById('test-field').focus();
document.title = 'Pencraft Test - Ready';
</script>
</body></html>
HTMLEOF
  $CHROME --headless --disable-gpu --load-extension="$PEN_CHROME_DIR" \
    --dump-dom "file:///tmp/pencraft-test.html" 2>/dev/null > "$OUT/evidence/pencraft-chrome-test.html"
  echo "Chrome test output: $(du -sh "$OUT/evidence/pencraft-chrome-test.html" | cut -f1)"
fi

# Grammarly Chrome extension test (headless)
if [ -n "$CHROME" ] && [ -d "$GRAM_CHROME_DIR" ] && [ -f "$GRAM_CHROME_DIR/manifest.json" ]; then
  echo "Grammarly Chrome extension test (headless)..."
  $CHROME --headless --disable-gpu --load-extension="$GRAM_CHROME_DIR" \
    --dump-dom "file:///tmp/pencraft-test.html" 2>/dev/null > "$OUT/evidence/grammarly-chrome-test.html"
  echo "Grammarly Chrome test output: $(du -sh "$OUT/evidence/grammarly-chrome-test.html" | cut -f1)"
fi

# ---------- 7. COMPARISON REPORT ----------
echo "--- [7] Comparison ---"
cat > "$OUT/reports/COMPARISON.md" << CMPEOF
# Pencraft vs Grammarly — Full Comparison
Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)
Lane: AWS Build Box $(hostname)
REA: 7.2.0

## Architecture
| Dimension | Pencraft | Grammarly |
|---|---|---|
| Desktop | Electron (Windows/macOS) | Electron (Windows/macOS/Linux) |
| Chrome Extension | MV3, open source | MV3, closed source |
| Firefox Extension | Yes (open source) | Yes (closed) |
| Safari Extension | — | Yes (.app bundle) |
| Mobile | — | iOS/Android |
| Open Source | Yes (MIT) | No |
| License | MIT (free for all) | Free/Pro/Enterprise |

## Extension Manifest Comparison
### Pencraft Chrome
$(cat "$OUT/evidence/pencraft-chrome-manifest.json" 2>/dev/null | python3 -c "import json,sys; m=json.load(sys.stdin); print('Permissions:', ', '.join(m.get('permissions',[]))); print('Host permissions:', ', '.join(m.get('host_permissions',[]))); print('Content scripts:', len(m.get('content_scripts',[]))); print('Background:', m.get('background',{}).get('service_worker','N/A'))" 2>/dev/null || echo "N/A")

### Grammarly Chrome
$(cat "$OUT/evidence/grammarly-chrome-manifest.json" 2>/dev/null | python3 -c "import json,sys; m=json.load(sys.stdin); print('Permissions:', ', '.join(m.get('permissions',[]))); print('Host permissions:', ', '.join(m.get('host_permissions',[]))); print('Content scripts:', len(m.get('content_scripts',[]))); print('Background:', m.get('background',{}).get('service_worker','N/A'))" 2>/dev/null || echo "N/A")

### Pencraft Firefox
$(cat "$OUT/evidence/pencraft-firefox-manifest.json" 2>/dev/null | python3 -c "import json,sys; m=json.load(sys.stdin); print('Permissions:', ', '.join(m.get('permissions',[]))); print('Host permissions:', ', '.join(m.get('host_permissions',[])))" 2>/dev/null || echo "N/A")

### Grammarly Firefox
$(cat "$OUT/evidence/grammarly-firefox-manifest.json" 2>/dev/null | python3 -c "import json,sys; m=json.load(sys.stdin); print('Permissions:', ', '.join(m.get('permissions',[]))); print('Host permissions:', ', '.join(m.get('host_permissions',[])))" 2>/dev/null || echo "N/A")

## Code Size
| Metric | Pencraft | Grammarly |
|---|---|---|
| Desktop JS (extracted) | $(du -sh "$PEN_ASR_DIR" 2>/dev/null \| cut -f1) | $(du -sh "$GRAM_ASR_DIR" 2>/dev/null \| cut -f1) |
| Chrome extension | $(du -sh "$PEN_CHROME_DIR" 2>/dev/null \| cut -f1) | $(du -sh "$GRAM_CHROME_DIR" 2>/dev/null \| cut -f1) |
| Firefox extension | $(du -sh "$PEN_FF_DIR" 2>/dev/null \| cut -f1) | $(du -sh "$GRAM_FF_DIR" 2>/dev/null \| cut -f1) |
| Source lines (TS/JS) | $(cat "$OUT/evidence/pencraft-source-lc.txt" 2>/dev/null) | N/A (closed) |

## API Endpoints
### Pencraft (from source)
$(grep -rhoE 'https?://[a-zA-Z0-9._/-]+' "$DL/pencraft-source" 2>/dev/null | grep -v "github\|node_modules\|\.md\|\.txt" | sort -u | head -30)

### Grammarly (from REA)
$(head -30 "$OUT/evidence/grammarly-endpoints.txt" 2>/dev/null)

## Feature Matrix
| Feature | Pencraft | Grammarly |
|---|---|---|
| Spelling | ✓ (local) | ✓ |
| Grammar | ✓ (local) | ✓ |
| AI Rewrites | ✓ (26 tools) | ✓ |
| Tone Analysis | ✓ | ✓ |
| Readability | ✓ | ✓ |
| Plagiarism | Local originality | ✓ (Pro) |
| Voice Profile | ✓ (local) | ✓ (cloud) |
| Style Guide | ✓ (local) | ✓ (cloud) |
| Snippets | ✓ | ✓ |
| Browser Extension | ✓ (Chrome+FF) | ✓ (Chrome+FF+Safari) |
| Desktop App | ✓ (Win+Mac) | ✓ (Win+Mac+Linux) |
| Mobile | — | ✓ (iOS+Android) |
| Open Source | ✓ | — |
| Local-First | ✓ | Partial |
| Cloud Sync | Optional (Planned) | ✓ |
| Team Features | Planned | ✓ |
| Pricing | Free (MIT) | Free/Pro/Enterprise |

## Evidence Files
$(ls -la "$OUT/evidence/" 2>/dev/null)

## Screenshots
$(ls -la "$OUT/screenshots/" 2>/dev/null)
CMPEOF
echo "Comparison: $(wc -l < "$OUT/reports/COMPARISON.md") lines"

# ---------- 8. FINAL SUMMARY ----------
echo "--- [8] Summary ---"
{
  echo "=== REAP LANE COMPLETE: $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="
  echo ""
  echo "Evidence files: $(ls "$OUT/evidence/" | wc -l)"
  for f in "$OUT/evidence/"*; do echo "  $(basename "$f") ($(du -sh "$f" | cut -f1))"; done
  echo ""
  echo "Reports:"
  for f in "$OUT/reports/"*; do echo "  $(basename "$f") ($(du -sh "$f" | cut -f1))"; done
  echo ""
  echo "Screenshots:"
  for f in "$OUT/screenshots/"*; do echo "  $(basename "$f") ($(du -sh "$f" | cut -f1))"; done
  echo ""
  echo "Total output: $(du -sh "$OUT" | cut -f1)"
} | tee "$OUT/SUMMARY.txt"
echo "=== LANE DONE ==="
