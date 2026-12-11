#!/usr/bin/env bash
# A clean Blade project with a copy of this repository as pkg/githubapp: blade
# sync, blade build of the quickstart, the quickstart run against the fake
# Responses API of tests/fake.ok (output compared with examples/quickstart.out), then
# every suite in tests/. Needs `okkama` and `blade` (0.7.5) on PATH; only
# 127.0.0.1 is contacted. OKKAMA_GITHUBAPP_CHECK_ONLY=1 stops after blade sync
# and type-checks and lints every program.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
work="${OKKAMA_GITHUBAPP_TEST_DIR:-$here/.test}/blade"
rm -rf "$work"
mkdir -p "$work/githubapp" "$work/app/src" "$work/app/tests" "$work/app/tools"
(cd "$here" && git ls-files -co --exclude-standard | grep -v '^\.test/' | rsync -a --files-from=- ./ "$work/githubapp/")
cd "$work/app"
cat > blade.toml <<TOML
[module]
name = "suite"
version = "1.0.0"

[build]
entry = "src/main.ok"
output = "target/quickstart.spb"

[dependencies]
githubapp = { path = "../githubapp", version = "0.1.0" }
TOML
cp "$here/examples/quickstart.ok" src/main.ok
cp "$here"/tests/*.ok tests/
cp "$here"/tools/*.ok tools/
blade sync
if [[ "${OKKAMA_GITHUBAPP_CHECK_ONLY:-}" == 1 ]]; then
    for f in src/main.ok tests/*.ok tools/*.ok; do
        echo "== okkama check + lint $f"
        okkama check "$f"
        okkama lint "$f"
    done
    exit 0
fi
blade build

# The quickstart against the fake GitHub API.
rm -f "$work/port" "$work/stop"
okkama run tools/fake_server.ok "$work/port" "$work/stop" &
fake=$!
trap 'touch "$work/stop"; wait "$fake" 2>/dev/null || true' EXIT
for _ in $(seq 1 100); do [[ -s "$work/port" ]] && break; sleep 0.1; done
port="$(cat "$work/port")"
okkama run tools/test_key.ok "$work/app-key.pem"
GITHUB_APP_ID=12345 GITHUB_APP_PRIVATE_KEY_FILE="$work/app-key.pem" GITHUB_API_BASE="http://127.0.0.1:$port" blade run -- acme/widgets > "$work/quickstart.out"
diff -u "$here/examples/quickstart.out" "$work/quickstart.out"

for f in tests/*.ok; do
    [[ "$(basename "$f")" == fake.ok || "$(basename "$f")" == keys.ok ]] && continue
    echo "== $(basename "$f" .ok)"
    okkama run -t "$f"
done
