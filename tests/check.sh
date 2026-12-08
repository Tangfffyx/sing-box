#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for file in build.sh sb.sh lib/*.sh tests/*.sh; do bash -n "$file"; done
bash tests/reliability.sh
bash tests/migration.sh
bash tests/export.sh
bash tests/telegram-tasks.sh
bash tests/subscription.sh
if [ -f tests/tg-center-unit.py ]; then
  python3 tests/tg-center-unit.py
fi
python3 tests/sub-server-unit.py
check_tmp="$(mktemp -d)"
trap 'rm -rf "$check_tmp"' EXIT
cp -R lib py build.sh "$check_tmp/"
bash "$check_tmp/build.sh"
cmp sb.sh "$check_tmp/sb.sh"
python3 - <<'PY'
import ast
from pathlib import Path
src = Path('py/tg_center_bot.py').read_text(encoding='utf-8')
ast.parse(src)
built = Path('sb.sh').read_text(encoding='utf-8')
assert '# __EMBED_PY__:' not in built, 'Unresolved embed placeholder in sb.sh'
marker = 'cat > "$TG_CENTER_APP" <<\'PY\'\n'
embedded = built.split(marker, 1)[1].split('\nPY\n', 1)[0]
ast.parse(embedded)
sub_src = Path('py/sub_server.py').read_text(encoding='utf-8')
sub_marker = 'cat > "$SUB_APP" <<\'PY\'\n'
sub_embedded = built.split(sub_marker, 1)[1].split('\nPY\n', 1)[0]
assert sub_embedded == sub_src.rstrip('\n'), 'embedded sub_server.py differs from py/sub_server.py'
ast.parse(sub_embedded)
print('PASS standalone & embedded Telegram / subscription Python syntax')
PY
