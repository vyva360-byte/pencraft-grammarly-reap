#!/usr/bin/env bash
# REAP v5 — definitive live test of Pencraft (robust esbuild JS API + abs pack path).
set -uo pipefail
REPO_DIR="$(pwd)"
echo "[note] REPO_DIR=$REPO_DIR"
ROOT=/root/builds/rea-pg
cd "$ROOT"
exec > >(tee -a "$ROOT/run5.log") 2>&1
export PATH=/usr/local/bin:/usr/bin:/bin:$PATH
EV="$ROOT/output/evidence"; mkdir -p "$EV"
[ -x "$ROOT/node22/bin/node" ] && export PATH="$ROOT/node22/bin:$PATH"
node -v
note(){ echo "[note] $1"; }
echo "===== REAP v5 START $(date -u +%Y-%m-%dT%H:%M:%SZ) ====="

FT="$ROOT/ftest5"; rm -rf "$FT"; mkdir -p "$FT"; cd "$FT"
echo '{"name":"pg5","type":"module","private":true}' > package.json
npm install --no-audit --no-fund harper.js@3.2.0 hunspell-asm@4.0.2 esbuild@0.28.2 2>&1 | tail -2

SRC="$ROOT/ftest4/pencraft-src"
if [ ! -d "$SRC" ]; then
  SRC="$ROOT/ftest5/pencraft-src"
  git clone --depth 1 https://github.com/Habiff/pencraft.git "$SRC" 2>&1 | tail -1
fi
note "repo src: $SRC"
ls "$SRC/desktop/electron/extension-bridge.ts" "$SRC/desktop/electron/engine/english.ts" 2>&1 | sed 's/^/  /'

# ---- Real Harper live (production english.ts) via esbuild JS API ----
cat > "$FT/harper-test.mjs" <<'MJS'
import { checkEnglish } from '/REPLACE_SRC/desktop/electron/engine/english.ts';
const SAMPLE = "Ths is a test paragrapth with several erors. I no longer go there anymore. Their going to the recieve store.";
const lints = await checkEnglish(SAMPLE, 'en');
console.log('[ft] Harper (REAL english.ts) issues:', lints.length);
console.log(JSON.stringify(lints.map(i=>({orig:i.original, fix:i.replacement, cat:i.category})), null, 1));
await import('node:fs').then(f=>f.writeFileSync(process.env.EV+'/pencraft-harper-live.json',
  JSON.stringify({generated:new Date().toISOString(), engine:'harper.js 3.2.0 (REAL english.ts)', sample:SAMPLE, issues:lints},null,2)));
process.exit(0);
MJS
sed -i "s|/REPLACE_SRC|$SRC|" "$FT/harper-test.mjs"
node -e "
  import('esbuild').then(async (eb) => {
    await eb.build({ entryPoints:['harper-test.mjs'], bundle:true, platform:'node', format:'esm',
      outfile:'harper.built.mjs', external:['harper.js','harper.js/binaryInlined'] });
    console.log('[ft] bundled harper-test OK');
  }).catch(e=>{console.log('[ft] esbuild ERR', e.message); process.exit(1);});
"
EV="$ROOT/output/evidence" node harper.built.mjs 2>&1 | tee "$EV/pencraft-harper-live.log" || note "harper live rc=$?"

# ---- Real bridge + real Harper, real WS round-trip (exactly the extension flow) ----
cat > "$FT/bridge-entry.mjs" <<'MJS'
import { ExtensionBridge } from '/REPLACE_SRC/desktop/electron/extension-bridge.ts';
import { checkEnglish } from '/REPLACE_SRC/desktop/electron/engine/english.ts';
import { writeFileSync } from 'node:fs';
const TOKEN = 'pg-live-bridge-test-token-0001';
const SAMPLE = "Ths is a test paragrapth with several erors. I no longer go there anymore. Their going to the recieve store.";
const checkOffline = async (text) => ({ issues: await checkEnglish(text, 'en'), languageName: 'English (US)' });
const bridge = new ExtensionBridge({
  getToken: () => TOKEN, liveEnabled: () => true, checkOffline,
  getDictionary: () => [], getSnippets: () => [{ id: 's1', trigger: '\\thanks', replacement: 'Thanks!' }],
  recordFix: () => {},
});
await bridge.start();
const { port } = bridge.getStatus();
console.log('[ft] REAL bridge on 127.0.0.1:' + port);
const health = await (await fetch('http://127.0.0.1:' + port + '/health')).json();
console.log('[ft] /health', JSON.stringify(health));
const res = await new Promise((resolve, reject) => {
  const ws = new WebSocket('ws://127.0.0.1:' + port + '/ws?token=' + encodeURIComponent(TOKEN));
  let welcome = null, result = null;
  const t = setTimeout(() => resolve({ timeout: true, welcome, result }), 8000);
  ws.addEventListener('open', () => ws.send(JSON.stringify({ type: 'check', id: 'req-1', text: SAMPLE })));
  ws.addEventListener('message', (ev) => {
    let m; try { m = JSON.parse(ev.data); } catch { return; }
    if (m.type === 'welcome') welcome = m;
    if (m.type === 'check_result') { result = m; clearTimeout(t); ws.close(); resolve({ welcome, result }); }
  });
  ws.addEventListener('error', (e) => { clearTimeout(t); reject(new Error('WS err ' + (e.message||''))); });
});
const out = { generated: new Date().toISOString(),
  test: 'Pencraft REAL bridge (shipped extension-bridge.ts) + REAL Harper (shipped english.ts), real WS over 127.0.0.1',
  port, health, welcome: res.welcome, request: { type: 'check', id: 'req-1', text: SAMPLE }, result: res.result };
writeFileSync(process.env.EV + '/pencraft-live-bridge.json', JSON.stringify(out, null, 2));
console.log('[ft] check_result =>', JSON.stringify(res.result).slice(0, 1200));
bridge.stop();
process.exit(0);
MJS
sed -i "s|/REPLACE_SRC|$SRC|g" "$FT/bridge-entry.mjs"
node -e "
  import('esbuild').then(async (eb) => {
    await eb.build({ entryPoints:['bridge-entry.mjs'], bundle:true, platform:'node', format:'esm',
      outfile:'bridge.built.mjs', external:['harper.js','harper.js/binaryInlined'] });
    console.log('[ft] bundled bridge-entry OK');
  }).catch(e=>{console.log('[ft] esbuild ERR', e.message); process.exit(1);});
"
EV="$ROOT/output/evidence" node bridge.built.mjs 2>&1 | tee "$EV/pencraft-live-bridge.log" || note "bridge live rc=$?"

# ---- Hunspell WAM live (REAL shipped dictionary from the mac bundle, absolute path) ----
HUPACK=""
for cand in \
  "$ROOT/staging/pencraft_mac/Pencraft.app/Contents/Resources/language-packs" ; do
  [ -d "$cand" ] && HUPACK=$(find "$cand" -maxdepth 2 -name '*.aff' 2>/dev/null | head -1 | xargs -r dirname)
done
[ -z "$HUPACK" ] && HUPACK=$(find "$ROOT/staging" -maxdepth 8 -name 'index.aff' 2>/dev/null | head -1 | xargs -r dirname)
[ -z "$HUPACK" ] && HUPACK=$(find "$SRC/desktop/resources/language-packs" -maxdepth 2 -name '*.aff' 2>/dev/null | head -1 | xargs -r dirname)
note "Hunspell pack (abs): $HUPACK"
cat > "$FT/hunspell.mjs" <<'MJS'
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
const dir = process.env.HUPACK;
let res = { ok:false, error:'no pack dir' };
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
    res = { ok:true, engine:'hunspell-asm (WAM)', pack:dir, lang:dir.split('/').pop(),
      results: ['teh','recieve','seperate','occassion','correct','teh'].map(w=>({word:w, correct:inst.spell(w), suggest:(inst.suggest(w)||[]).slice(0,4)})) };
  } catch(e) { res = { ok:false, error:String(e) }; }
}
console.log('[ft] hunspell:', JSON.stringify(res));
await import('node:fs').then(f=>f.writeFileSync(process.env.EV+'/pencraft-hunspell-live.json', JSON.stringify(res,null,2)));
process.exit(0);
MJS
HUPACK="$HUPACK" EV="$ROOT/output/evidence" node hunspell.mjs 2>&1 | tee "$EV/pencraft-hunspell-live.log" || true

# ---- HARVEST + PUSH ----
echo "===== HARVEST ====="
cd "$REPO_DIR"
mkdir -p evidence
cp -a "$EV/." evidence/ 2>/dev/null
[ -f "$ROOT/run5.log" ] && cp -a "$ROOT/run5.log" evidence/run5.log
git add -f evidence 2>/dev/null; git add -A 2>/dev/null
n=$(git diff --cached --name-only 2>/dev/null | wc -l)
echo "STAGED=$n"
[ "$n" -gt 0 ] && git -c user.email=rip@habiff.si -c user.name=Ripper commit -m "REAP v5: Pencraft live Harper + bridge (real WS) + Hunspell (shipped dict) $(date -u +%Y%m%d)" >/dev/null 2>&1
TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-__TOKEN__}}"
git push "https://x-access-token:${TOKEN}@github.com/vyva360-byte/pencraft-grammarly-reap.git" HEAD:master 2>&1 | tail -5
echo "PUSH_RC=${PIPESTATUS[0]}"
echo "EVIDENCE_FILES=$(find evidence -type f 2>/dev/null | wc -l)"
echo "REAP v5 DONE $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "BUILD_BOX_DONE rc=0"
