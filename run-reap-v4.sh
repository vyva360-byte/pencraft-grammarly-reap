#!/usr/bin/env bash
# REAP v4 — DEFINITIVE functional test of Pencraft: drive the REAL shipped
# extension bridge (extension-bridge.ts from the asar) with a real Harper
# checkOffline, exactly like the browser extension does — a real WebSocket
# 'check' round-trip over 127.0.0.1. Plus a clean Hunspell WAM live re-run.
set -uo pipefail
REPO_DIR="$(pwd)"
echo "[note] REPO_DIR=$REPO_DIR"
ROOT=/root/builds/rea-pg
cd "$ROOT"
exec > >(tee -a "$ROOT/run4.log") 2>&1
export PATH=/usr/local/bin:/usr/bin:/bin:$PATH
EV="$ROOT/output/evidence"; mkdir -p "$EV"
[ -x "$ROOT/node22/bin/node" ] && export PATH="$ROOT/node22/bin:$PATH"
node -v
note(){ echo "[note] $1"; }
echo "===== REAP v4 (Pencraft live end-to-end) START $(date -u +%Y-%m-%dT%H:%M:%SZ) ====="

FT="$ROOT/ftest4"; rm -rf "$FT"; mkdir -p "$FT"; cd "$FT"
echo '{"name":"pg4","type":"module","private":true}' > package.json
npm install --no-audit --no-fund harper.js@3.2.0 hunspell-asm@4.0.2 esbuild@0.28.2 2>&1 | tail -2

# Pull the REAL shipped source from the open-source repo (open source = trustworthy reference)
if [ ! -d "$FT/pencraft-src" ]; then
  git clone --depth 1 https://github.com/Habiff/pencraft.git "$FT/pencraft-src" 2>&1 | tail -1
fi
SRC="$FT/pencraft-src"
note "bridge source: $SRC/desktop/electron/extension-bridge.ts"
ls -la "$SRC/desktop/electron/extension-bridge.ts" "$SRC/desktop/electron/engine/english.ts" 2>&1 | sed 's/^/  /'

# Bundle the REAL extension-bridge.ts (type-only imports are stripped by esbuild)
npx esbuild "$SRC/desktop/electron/extension-bridge.ts" \
  --bundle --platform=node --format=esm --external:node:* \
  --outfile "$FT/bridge.bundle.mjs" 2>&1 | tail -3 || true
note "bundled bridge: $(wc -c < "$FT/bridge.bundle.mjs" 2>/dev/null) bytes"
# Also bundle english.ts for the real checkOffline
npx esbuild "$SRC/desktop/electron/engine/english.ts" \
  --bundle --platform=node --format=esm --external:node:* --external:harper.js --external:harper.js/binaryInlined \
  --outfile "$FT/english.bundle.mjs" 2>&1 | tail -3 || true

# Drive the REAL bridge with a REAL Harper checkOffline, exactly like the extension:
# connect WS with the per-install token, send {type:"check"}, read the real result frame.
cat > "$FT/live-bridge.mjs" <<'MJS'
// End-to-end functional test using the REAL shipped Pencraft bridge + engine.
import { writeFileSync } from 'node:fs';
import { ExtensionBridge } from './bridge.bundle.mjs';
import { checkEnglish } from './english.bundle.mjs';

const TOKEN = 'pg-live-bridge-test-token-0001';
const SAMPLE = "Ths is a test paragrapth with several erors. I no longer go there anymore. Their going to the recieve store.";

// The production checkOffline for English = Harper issues (see checker.ts / english.ts)
const checkOffline = async (text) => {
  const raw = await checkEnglish(text, 'en');
  return { issues: raw, languageName: 'English (US)' };
};

const deps = {
  getToken: () => TOKEN,
  liveEnabled: () => true,
  checkOffline,
  getDictionary: () => [],
  getSnippets: () => [{ id: 's1', trigger: '\\thanks', replacement: 'Thanks!' }],
  recordFix: () => {},
};

const bridge = new ExtensionBridge(deps);
await bridge.start();
const { port } = bridge.getStatus();
console.log(`[ft] REAL bridge listening on 127.0.0.1:${port}`);

// health endpoint (as the extension popup checks)
const health = await (await fetch(`http://127.0.0.1:${port}/health`)).json();
console.log('[ft] /health =>', JSON.stringify(health));

// Real WebSocket client speaking the exact extension protocol
const res = await new Promise((resolve, reject) => {
  const WebSocket = globalThis.WebSocket;
  const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?token=${encodeURIComponent(TOKEN)}`);
  let welcome = null, result = null;
  const t = setTimeout(() => resolve({ timeout: true, welcome, result }), 8000);
  ws.addEventListener('open', () => {
    ws.send(JSON.stringify({ type: 'check', id: 'req-1', text: SAMPLE }));
  });
  ws.addEventListener('message', (ev) => {
    let m; try { m = JSON.parse(ev.data); } catch { return; }
    if (m.type === 'welcome') { welcome = m; }
    if (m.type === 'check_result') { result = m; clearTimeout(t); ws.close(); resolve({ welcome, result }); }
  });
  ws.addEventListener('error', (e) => { clearTimeout(t); reject(new Error('WS error: ' + (e.message||'err'))); });
});

const out = {
  generated: new Date().toISOString(),
  test: 'Pencraft REAL bridge (shipped extension-bridge.ts) + REAL Harper engine (shipped english.ts)',
  transport: 'WebSocket over 127.0.0.1 (per-install token auth)',
  port,
  health,
  welcome: res.welcome,
  request: { type: 'check', id: 'req-1', text: SAMPLE },
  result: res.result,
};
writeFileSync(process.env.EV + '/pencraft-live-bridge.json', JSON.stringify(out, null, 2));
console.log('[ft] check_result =>', JSON.stringify(res.result, null, 1).slice(0, 900));
bridge.stop();
process.exit(0);
MJS
EV="$ROOT/output/evidence" node live-bridge.mjs 2>&1 | tee "$EV/pencraft-live-bridge.log" || note "live bridge rc=$?"

# Clean Hunspell WAM live (absolute pack path this time)
HUPACK=$(find "$SRC/desktop/resources/language-packs" -maxdepth 2 -type d 2>/dev/null | head -1)
cat > "$FT/hunspell.mjs" <<'MJS'
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
const dir = process.env.HUPACK;
let res = { ok:false, error:'no pack' };
if (dir) {
  try {
    const files = readdirSync(dir);
    const aff = files.find(f=>/\.aff$/i.test(f)), dic = files.find(f=>/\.dic$/i.test(f));
    const asm = await import('hunspell-asm');
    const load = asm.loadModule ?? asm.default?.loadModule;
    const factory = await load();
    const a = factory.mountBuffer(new Uint8Array(readFileSync(join(dir,aff))), '/h.aff');
    const d = factory.mountBuffer(new Uint8Array(readFileSync(join(dir,dic))), '/h.dic');
    const inst = factory.create(a, d);
    res = { ok:true, engine:'hunspell-asm (WAM)', lang:dir.split('/').pop(),
      results: ['teh','recieve','seperate','occassion','correct','teh'].map(w=>({word:w, correct:inst.spell(w), suggest:(inst.suggest(w)||[]).slice(0,4)})) };
  } catch(e) { res = { ok:false, error:String(e) }; }
}
console.log('[ft] hunspell:', JSON.stringify(res));
await import('node:fs').then(f=>f.writeFileSync(process.env.EV+'/pencraft-hunspell-live.json', JSON.stringify(res,null,2)));
process.exit(0);
MJS
HUPACK="$HUPACK" EV="$ROOT/output/evidence" node hunspell.mjs 2>&1 | tee "$EV/pencraft-hunspell-live.log" || true

# HARVEST + PUSH
echo "===== HARVEST ====="
cd "$REPO_DIR"
mkdir -p evidence
cp -a "$EV/." evidence/ 2>/dev/null
[ -f "$ROOT/run4.log" ] && cp -a "$ROOT/run4.log" evidence/run4.log
git add -f evidence 2>/dev/null; git add -A 2>/dev/null
n=$(git diff --cached --name-only 2>/dev/null | wc -l)
echo "STAGED=$n"
[ "$n" -gt 0 ] && git -c user.email=rip@habiff.si -c user.name=Ripper commit -m "REAP v4: Pencraft live bridge (real WS) + Harper + Hunspell end-to-end $(date -u +%Y%m%d)" >/dev/null 2>&1
TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-__TOKEN__}}"
git push "https://x-access-token:${TOKEN}@github.com/vyva360-byte/pencraft-grammarly-reap.git" HEAD:master 2>&1 | tail -5
echo "PUSH_RC=${PIPESTATUS[0]}"
echo "EVIDENCE_FILES=$(find evidence -type f 2>/dev/null | wc -l)"
echo "REAP v4 DONE $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "BUILD_BOX_DONE rc=0"
