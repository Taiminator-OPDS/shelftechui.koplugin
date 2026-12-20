#!/bin/sh
# Prune + verify + package. Run on every release: python3/luajit build of the
# source tree into dist/, bytecode and translation equivalence checks, zip.
set -e
cd "$(dirname "$0")/.."
LJ=/home/claude/kor/lib/koreader/luajit
export LD_LIBRARY_PATH=/home/claude/kor/lib/koreader/libs
# (no KOReader emulator here: the system's LuaJIT does the same checks)
[ -x "$LJ" ] || LJ=$(command -v luajit)
python3 tools/build.py shelftechui.koplugin dist/shelftechui.koplugin
(cd shelftechui.koplugin && find . -name '*.lua') | $LJ tools/verify.lua shelftechui.koplugin dist/shelftechui.koplugin
(cd shelftechui.koplugin && find . -name '*.po') | $LJ tools/verify_po.lua shelftechui.koplugin dist/shelftechui.koplugin
find dist -type d -empty -delete
rm -f /mnt/user-data/outputs/shelftechui.zip
(cd dist && zip -qr -9 /mnt/user-data/outputs/shelftechui.zip shelftechui.koplugin)
ls -la /mnt/user-data/outputs/shelftechui.zip
# the Kindle extras (beta): their own zip, beside the plugin's
rm -f /mnt/user-data/outputs/shelftechui-kindle-extras.zip
(cd kindle-extras && find stui_extras -name '._*' -delete && zip -qr -9 /mnt/user-data/outputs/shelftechui-kindle-extras.zip stui_extras README.md -x 'stui_extras/backup/*' 'stui_extras/screens/*' 'stui_extras/log.txt')
ls -la /mnt/user-data/outputs/shelftechui-kindle-extras.zip
