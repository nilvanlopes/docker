#!/usr/bin/env bash
set -euo pipefail

MAKE_CMD="${MAKE_CMD:-make}"
ORDER=(
  tunnel
  traefik
  adguard
  authentik
  authentik-outpost-traefik
  authentik-outpost-portainer
  authentik-outpost-foundry
  authentik-outpost-fichasrpg
  authentik-outpost-fred
  authentik-outpost-meu-site
  authentik-outpost-n8n
  crowdsec
  portainer
  foundry
  foundry-signup
  honcho
  fichasrpg
  meusite
  dev-fichasrpg
  dev-meu-site
  n8n
  homeassistant
  waha
  9router
  qbittorrent
  excalidraw
  stremio
  whoami
  ollama
  floci
  job-application-automation-ollama
  fred
  curriculum-optimizer
)

is_running_stack() {
  local stack="$1"
  local replicas running desired

  while read -r replicas; do
    [[ -n "$replicas" ]] || continue
    running="${replicas%%/*}"
    desired="${replicas##*/}"

    if [[ "$desired" =~ ^[0-9]+$ && "$running" =~ ^[0-9]+$ && "$desired" -gt 0 && "$running" -lt "$desired" ]]; then
      return 1
    fi
  done < <(docker stack services "$stack" --format '{{.Replicas}}' 2>/dev/null)

  docker stack services "$stack" --format '{{.Replicas}}' 2>/dev/null | grep -q '^[1-9][0-9]*/[1-9][0-9]*$'
}

is_running_compose() {
  local dir="$1"
  shift
  (cd "$dir" && docker compose "$@" ps --services --filter status=running 2>/dev/null | grep -q .)
}

is_running_container() {
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$1"
}

is_running_ollama_provider() {
  is_running_container ollama-local || is_running_container job-application-automation-ollama
}

service_is_running() {
  case "$1" in
    ollama) is_running_ollama_provider ;;
    meusite) is_running_stack meu-site ;;
    dev-fichasrpg) is_running_container fichasrpg-dev && docker service ls --format '{{.Name}} {{.Replicas}}' 2>/dev/null | awk '$1 == "fichasrpg_dev_api" && $2 ~ /^[1-9][0-9]*\/[1-9][0-9]*$/ { found=1 } END { exit !found }' ;;
    dev-meu-site) is_running_stack meu-site-dev ;;
    job-application-automation-ollama) is_running_ollama_provider ;;
    curriculum-optimizer) is_running_compose curriculum-optimizer ;;
    9router) is_running_stack ninerouter ;;
    *) is_running_stack "$1" ;;
  esac
}

deploy_one() {
  local target="deploy-$1"
  case "$1" in dev-fichasrpg|dev-meu-site) target="$1" ;; esac
  "$MAKE_CMD" --no-print-directory "$target"
}

canonical_service() {
  case "$1" in
    adguard.localnetwork) printf '%s' adguard ;;
    fred.localnetwork) printf '%s' fred ;;
    waha.localnetwork) printf '%s' waha ;;
    stremio.localnetwork) printf '%s' stremio ;;
    9router.localnetwork) printf '%s' 9router ;;
    fichasrpg.localnetwork) printf '%s' dev-fichasrpg ;;
    meusite.localnetwork|meu-site.localnetwork|mysite.localnetwork) printf '%s' dev-meu-site ;;
    meu-site) printf '%s' meusite ;;
    *) printf '%s' "$1" ;;
  esac
}

deploy_list() {
  local input="$1" token svc
  local -a tokens=()
  local -A selected=()
  local -a pids=()
  local failed=0

  input="${input//,/ }"
  input="${input//$'\n'/ }"
  input="${input//$'\r'/ }"
  read -r -a tokens <<< "$input"
  if ((${#tokens[@]} == 0)); then
    echo 'ERRO: selecione ao menos um serviço.' >&2
    return 1
  fi
  for token in "${tokens[@]}"; do
    svc="$(canonical_service "$token")"
    if [[ ! " ${ORDER[*]} " == *" $svc "* ]]; then
      echo "ERRO: serviço desconhecido: $token" >&2
      return 1
    fi
    selected["$svc"]=1
  done

  # Prepare shared internal networks before dispatching services that use them.
  for svc in authentik floci; do
    if [[ -n "${selected[$svc]:-}" ]]; then
      deploy_one "$svc" || return 1
      unset 'selected[$svc]'
    fi
  done

  # deploy-meusite includes this outpost; avoid deploying it twice.
  if [[ -n "${selected[meusite]:-}" ]]; then
    unset 'selected[authentik-outpost-meu-site]'
  fi

  for svc in "${ORDER[@]}"; do
    if [[ -n "${selected[$svc]:-}" ]]; then
      case "$svc" in
        dev-fichasrpg|dev-meu-site) continue ;;
        # These two Compose projects compete for localhost:11434. Keep them
        # out of the parallel batch and let their existing guards decide.
        ollama|job-application-automation-ollama) continue ;;
      esac
      deploy_one "$svc" &
      pids+=("$!")
    fi
  done

  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      failed=1
    fi
  done

  for svc in ollama job-application-automation-ollama dev-fichasrpg dev-meu-site; do
    if [[ -n "${selected[$svc]:-}" ]]; then
      deploy_one "$svc" || failed=1
    fi
  done

  return "$failed"
}

if [[ -n "${SERVICES:-}" ]]; then
  if [[ "${SERVICES}" == "all" ]]; then
    all_services=()
    for svc in "${ORDER[@]}"; do
      case "$svc" in dev-fichasrpg|dev-meu-site) continue ;; esac
      all_services+=("$svc")
    done
    deploy_list "${all_services[*]}"
  else
    deploy_list "${SERVICES}"
  fi
  echo "✓ Deploy concluído"
  exit 0
fi

if [[ ! -t 0 ]]; then
  echo 'ERRO: modo interativo requer TTY. Use SERVICES="all" ou SERVICES="svc1 svc2".' >&2
  exit 1
fi

if ! command -v whiptail >/dev/null 2>&1; then
  echo "ERRO: whiptail não encontrado. Instale whiptail ou use SERVICES=..." >&2
  exit 1
fi

items=()
for svc in "${ORDER[@]}"; do
  if ! service_is_running "$svc"; then
    case "$svc" in
      adguard) items+=("$svc" "adguard.localnetwork" off) ;;
      fred) items+=("$svc" "fred.localnetwork" off) ;;
      waha) items+=("$svc" "waha.localnetwork" off) ;;
      stremio) items+=("$svc" "stremio.localnetwork" off) ;;
      9router) items+=("$svc" "9router.localnetwork" off) ;;
      dev-fichasrpg) items+=("$svc" "fichasrpg.localnetwork" off) ;;
      dev-meu-site) items+=("$svc" "meusite.localnetwork / meu-site.localnetwork / mysite.localnetwork" off) ;;
      *) items+=("$svc" "" off) ;;
    esac
  fi
done

if ((${#items[@]} == 0)); then
  echo "Tudo já está rodando."
  exit 0
fi

selected_output="$(
  whiptail \
    --title "Deploy de serviços" \
    --checklist "Use ESPACO para marcar/desmarcar e ENTER para iniciar o deploy." \
    28 88 18 \
    "${items[@]}" \
    3>&1 1>&2 2>&3
)" || {
  echo "Cancelado."
  exit 0
}

if [[ -z "${selected_output}" ]]; then
  echo "Nenhum serviço selecionado."
  exit 0
fi

selected_output="${selected_output//\"/}"
selected_output="${selected_output//$'\n'/ }"
deploy_list "${selected_output}"
echo "✓ Deploy concluído"
