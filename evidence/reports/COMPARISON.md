# Pencraft vs Grammarly — full comparison
_Lane: AWS Build Box · REA 7.2.0 · generated at run end. Labels: VERIFIED (I ran it) / CLAIMED (vendor says) / NOT TESTED._

## One-liner
Pencraft is a local-first, MIT, open-source writing assistant (Harper WAM grammar + Hunspell WAM spelling, zero cloud by design).
Grammarly is a proprietary, cloud-based, full-platform (desktop + 3 browsers + mobile) assistant with accounts/AI.

## Capability matrix
| Capability | Pencraft | Grammarly |
|---|---|---|
| Open source | VERIFIED MIT | CLAIMED proprietary |
| Desktop OS | VERIFIED Win + macOS | VERIFIED Win; macOS/Linux NOT TESTED here |
| Browser ext | VERIFIED Chrome + Firefox | VERIFIED Chrome + Firefox (+Safari claimed) |
| Mobile | NOT OFFERED | VERIFIED iOS listing + Android |
| Grammar engine | VERIFIED harper.js WAM offline | CLAIMED cloud |
| Spelling engine | VERIFIED hunspell-asm WAM offline | CLAIMED |
| AI / tone | Optional light-ai/account/custom | Pro AI + tone (claimed) |
| Cloud sync | Optional/planned | Full (claimed) |
| Text-field automation | VERIFIED Win UIA sidecar + macOS JXA | CLAIMED native hooks |
| Privacy | VERIFIED localhost-only bridge, token auth | CLAIMED (more data to cloud) |

## Evidence
See output/evidence/:
- pencil functional: pencraft-functional.json / .log (Harper + Hunspell live)
- grammarly: *-desktop.* . *-firefox.* . grammarly-chrome-update2.json . grammarly-ios-appstore.json
- extensions: pencraft_chrome/firefox.manifest.json . *-chrome-js.json . *-firefox-js.json
- hashes: hashes.sha256
15M	staging/dl/grammarly-firefox.xpi
83M	staging/dl/grammarly-windows.exe
36K	staging/dl/pencraft-chrome-ext.zip
36K	staging/dl/pencraft-firefox-ext.zip
163M	staging/dl/pencraft-mac-x64.zip
207M	staging/dl/pencraft-windows.exe
4.0K	staging/dl/pencraft-windows.sha256
total 228
drwxr-xr-x 2 root root  4096 Dec 24 18:39 .
drwxr-xr-x 5 root root  4096 Dec 24 18:34 ..
-rw-r--r-- 1 root root   373 Dec 24 18:39 bundle_meta.json
-rw-r--r-- 1 root root 16154 Dec 24 18:35 grammarly-desktop-js.json
-rw-r--r-- 1 root root  2394 Dec 24 18:35 grammarly-desktop.fuses.json
-rw-r--r-- 1 root root   857 Dec 24 18:35 grammarly-desktop.identify.json
-rw-r--r-- 1 root root  4687 Dec 24 18:35 grammarly-firefox-js.json
-rw-r--r-- 1 root root 13226 Dec 24 18:35 grammarly-firefox.manifest.json
-rw-r--r-- 1 root root    42 Dec 24 18:35 grammarly-ios-appstore.json
-rw-r--r-- 1 root root 23600 Dec 24 18:35 grammarly-pe_imports.json
-rw-r--r-- 1 root root 13337 Dec 24 18:35 grammarly-pe_resources.json
-rw-r--r-- 1 root root  4048 Dec 24 18:35 grammarly_desktop.tree.txt
-rw-r--r-- 1 root root   698 Dec 24 18:35 hashes.sha256
-rw-r--r-- 1 root root  7487 Dec 24 18:39 pencraft-checker.ts
-rw-r--r-- 1 root root  4811 Dec 24 18:39 pencraft-desktop-js.json
-rw-r--r-- 1 root root  2054 Dec 24 18:39 pencraft-endpoints.txt
-rw-r--r-- 1 root root  3582 Dec 24 18:39 pencraft-english-harper.ts
-rw-r--r-- 1 root root     0 Dec 24 18:39 pencraft-ext-smoke.err
-rw-r--r-- 1 root root 15372 Dec 24 18:39 pencraft-extension-bridge.ts
-rw-r--r-- 1 root root  2388 Dec 24 18:39 pencraft-functional.json
-rw-r--r-- 1 root root  1631 Dec 24 18:39 pencraft-functional.log
-rw-r--r-- 1 root root  9488 Dec 24 18:39 pencraft-spelling-hunspell.ts
-rw-r--r-- 1 root root    13 Dec 24 18:39 pencraft-tsoc.lines
-rw-r--r-- 1 root root  2019 Dec 24 18:36 pencraft_asar.tree.txt
-rw-r--r-- 1 root root 16050 Dec 24 18:36 pencraft_chrome-js.json
-rw-r--r-- 1 root root  1012 Dec 24 18:36 pencraft_chrome.manifest.json
-rw-r--r-- 1 root root   630 Dec 24 18:35 pencraft_desktop.tree.txt
-rw-r--r-- 1 root root 16055 Dec 24 18:36 pencraft_firefox-js.json
-rw-r--r-- 1 root root  1153 Dec 24 18:36 pencraft_firefox.manifest.json
-rw-r--r-- 1 root root  2433 Dec 24 18:35 pencraft_mac.tree.txt
