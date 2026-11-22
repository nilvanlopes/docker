#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

export DEPLOY_TEST_LOG="$test_dir/targets"
export MAKE_CMD="$test_dir/fake-make"
cat >"$MAKE_CMD" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == --no-print-directory && $# == 2 ]]
printf '%s\n' "$2" >>"$DEPLOY_TEST_LOG"
EOF
chmod +x "$MAKE_CMD"

SERVICES='fred, fred.localnetwork  waha.localnetwork adguard.localnetwork stremio.localnetwork 9router.localnetwork fichasrpg.localnetwork meu-site.localnetwork mysite.localnetwork' \
  bash scripts/deploy-select.sh
diff -u <(printf '%s\n' deploy-9router deploy-adguard deploy-fred deploy-stremio deploy-waha dev-fichasrpg dev-meu-site) \
  <(LC_ALL=C sort "$DEPLOY_TEST_LOG")

: >"$DEPLOY_TEST_LOG"
SERVICES='all' bash scripts/deploy-select.sh
for target in deploy-authentik-outpost-fred deploy-foundry-signup deploy-honcho deploy-meusite; do
  grep -Fxq "$target" "$DEPLOY_TEST_LOG"
done
if grep -Eq '^(dev-|deploy-authentik-outpost-meu-site$)' "$DEPLOY_TEST_LOG"; then
  echo 'SERVICES=all incluiu desenvolvimento ou duplicou o outpost do portfólio.' >&2
  exit 1
fi

: >"$DEPLOY_TEST_LOG"
if SERVICES='fred.localnetwork inexistente.localnetwork' bash scripts/deploy-select.sh; then
  echo 'O seletor aceitou um serviço desconhecido.' >&2
  exit 1
fi
test ! -s "$DEPLOY_TEST_LOG"
