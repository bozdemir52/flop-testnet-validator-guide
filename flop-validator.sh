#!/usr/bin/env bash
set -euo pipefail

# Customizable via environment variables:
#   FLOP_BUNDLE_DIR  (default: $HOME/flop/validator-public-testnet)
#   FLOP_PRUNED_DIR  (default: $HOME/flop-pruned)
[ -f /etc/default/flop-validator ] && source /etc/default/flop-validator

DIR="${FLOP_BUNDLE_DIR:-$HOME/flop/validator-public-testnet}"
PRUNED_DIR="${FLOP_PRUNED_DIR:-$HOME/flop-pruned}"
OVERRIDE="$PRUNED_DIR/pruned.override.yml"
STATE_FILE="$PRUNED_DIR/current-image.env"
PREV_FILE="$PRUNED_DIR/current-image.env.prev"
EP_HASH_FILE="$PRUNED_DIR/last-upstream-entrypoint.sha256"

die() { echo "ERROR: $*" >&2; exit 1; }

load_project() {
  [ -d "$DIR" ] || die "Bundle directory not found: $DIR"
  [ -f "$DIR/.env" ] || die ".env not found: $DIR/.env"
  cd -P "$DIR"
  COMPOSE_PROJECT_NAME="$(sed -n 's/^COMPOSE_PROJECT_NAME="\?\([^"]*\)"\?$/\1/p' .env)"
  [ -n "$COMPOSE_PROJECT_NAME" ] || die "Failed to read COMPOSE_PROJECT_NAME"
  export COMPOSE_PROJECT_NAME
  C="${COMPOSE_PROJECT_NAME}-validator-1"
}

check_ready() {
  local phase
  phase="$(jq -r '.phase // empty' .join-status.json)"
  [ "$phase" = "ready_for_promotion" ] || die ".join-status.json phase='$phase' (expected ready_for_promotion)"
}

read_img_var() {
  local f="$1"
  [ -f "$f" ] || return 1
  sed -n 's/^ACTIVE_FLOP_NODE_IMAGE="\(.*\)"$/\1/p' "$f"
}

read_env_img() {
  sed -n 's/^FLOP_NODE_IMAGE="\?\([^"]*\)"\?$/\1/p' "$DIR/.env"
}

uses_override() {
  [ -f "$OVERRIDE" ]
}

dc() {
  local img="$1"; shift
  local -a files=(-f docker-compose.validator-join.yml)
  if uses_override; then
    files+=(-f "$OVERRIDE")
  fi
  COMPOSE_PROFILES=signing FLOP_NODE_IMAGE="$img" NODE_ROLE=validator RPC_METHODS=safe \
    docker compose "${files[@]}" --env-file .env "$@"
}

preview_and_validate() {
  local img="$1" rendered
  dc "$img" config -q
  rendered="$(dc "$img" config validator)"
  if grep -Eq 'RPC_MAX_RESPONSE_SIZE:[[:space:]]*("[^"]+"|[^"[:space:]]+)' <<< "$rendered"; then
    die "Non-empty RPC_MAX_RESPONSE_SIZE found in config (#2399 rule)"
  fi
  if uses_override; then
    if grep -q 'devnet-node-entrypoint.sh' "$OVERRIDE" && ! grep -q '/usr/local/bin/devnet-node-entrypoint.sh' <<< "$rendered"; then
      die "devnet-node-entrypoint.sh bind mount not present in rendered config"
    fi
    if ! grep -Eq 'POOL_TYPE:[[:space:]]*"?single-state"?' <<< "$rendered"; then
      die "POOL_TYPE: single-state not found in rendered config"
    fi
  else
    if ! grep -Eq 'STATE_PRUNING:[[:space:]]*"?1000"?' <<< "$rendered"; then
      echo "WARNING: STATE_PRUNING=1000 not detected (bundle may be archive mode)."
    fi
  fi
  echo "--- Compose preview ---"
  printf '%s\n' "$rendered" | grep -E 'image:|PRUNING|POOL_TYPE|DB_CACHE|TRIE_CACHE|devnet-node-entrypoint' || true
}

confirm_or_exit() {
  local prompt="$1" ans
  read -r -p "$prompt [yes/NO]: " ans
  [ "${ans,,}" = "yes" ] || { echo "Canceled."; exit 0; }
}

save_state() {
  local new_img="$1" cur_img=""
  mkdir -p "$PRUNED_DIR"
  cur_img="$(read_img_var "$STATE_FILE" || true)"
  umask 077
  if [ -n "$cur_img" ] && [ "$cur_img" != "$new_img" ]; then
    printf 'ACTIVE_FLOP_NODE_IMAGE="%s"\n' "$cur_img" > "$PREV_FILE"
  fi
  printf 'ACTIVE_FLOP_NODE_IMAGE="%s"\n' "$new_img" > "$STATE_FILE"
}

rpc() {
  local port="$1" method="$2" params="${3:-[]}"
  curl -s --max-time 5 -H "Content-Type: application/json" \
    -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$method\",\"params\":$params}" \
    "http://127.0.0.1:$port" || true
}

cmd_status() {
  load_project
  echo "--- Mode and image records ---"
  if uses_override; then
    echo "Mode:     override ($OVERRIDE)"
  else
    echo "Mode:     native bundle (no pruned.override.yml)"
  fi
  echo "Running:  $(docker inspect -f '{{.Config.Image}}' "$C" 2>/dev/null || echo '(none)')"
  echo "Active:   $(read_img_var "$STATE_FILE" || echo '(none)')"
  echo "Previous: $(read_img_var "$PREV_FILE" || echo '(none)')"
  echo ".env:     $(read_env_img || echo '(none)')"

  echo "--- Containers ---"
  docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | grep -E "NAMES|${COMPOSE_PROJECT_NAME}" || true

  echo "--- Active flags (rpc-max-response-size must be absent) ---"
  docker exec "$C" sh -c 'tr "\0" " " < /proc/1/cmdline; echo' 2>/dev/null | \
    grep -o -E -- '--(state|blocks)-pruning [^ ]+|--pool-type [^ ]+|--db-cache [^ ]+|--trie-cache-size [^ ]+|--rpc-max-response-size [^ ]+' || true

  local port best_hex fh fin_hex
  port="$(docker port "$C" 9944 2>/dev/null | awk -F: 'NR==1{print $2}' || true)"
  if [ -n "$port" ]; then
    echo "--- RPC ---"
    echo "system_version: $(rpc "$port" system_version | jq -r '.result // "no response"')"
    rpc "$port" system_health | jq '.result // "no response"'
    best_hex="$(rpc "$port" chain_getHeader | jq -r '.result.number // empty')"
    fh="$(rpc "$port" chain_getFinalizedHead | jq -r '.result // empty')"
    fin_hex="$([ -n "$fh" ] && rpc "$port" chain_getHeader "[\"$fh\"]" | jq -r '.result.number // empty' || true)"
    [ -n "$best_hex" ] && [ -n "$fin_hex" ] && printf 'best=#%d finalized=#%d (lag: %d)\n' "$best_hex" "$fin_hex" "$((best_hex - fin_hex))" || echo "best/finalized unavailable"
  fi

  echo "--- Queue warnings (last 1m) ---"
  docker logs --since 1m "$C" 2>&1 | grep -c 'did not match the local ordered queue' || true

  echo "--- Block production (Pre-sealed, last 30m) ---"
  docker logs --since 30m "$C" 2>&1 | grep 'Pre-sealed block for proposal at' | tail -n 5 || true

  echo "--- Resources ---"
  docker stats --no-stream "$C" 2>/dev/null || true
}

cmd_recreate() {
  load_project
  check_ready
  local img
  img="$(read_img_var "$STATE_FILE" || read_env_img)" || die "Failed to read active image"
  [ -n "$img" ] || die "ACTIVE_FLOP_NODE_IMAGE is empty"
  [ -n "$(dc "$img" ps -a -q validator)" ] || die "validator container not found (wrong project/directory?)"
  preview_and_validate "$img"
  confirm_or_exit "Recreate only the validator container with the config above?"
  dc "$img" up -d --no-deps validator
}

cmd_upgrade() {
  local new_img="${1:-}" expected_rev="${2:-}" actual_rev new_ep_hash old_ep_hash
  [ -n "$new_img" ] && [ -n "$expected_rev" ] || die "Usage: flop-validator upgrade <image@sha256:...> <expected-revision>"
  [[ "$new_img" == *"@sha256:"* ]] || die "Image must be pinned with an @sha256: digest"

  load_project
  check_ready
  [ -n "$(dc "$new_img" ps -a -q validator)" ] || die "validator container not found (wrong project/directory?)"

  echo "--- Pulling new image ---"
  docker pull "$new_img"

  actual_rev="$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$new_img")"
  [ "$actual_rev" = "$expected_rev" ] || die "Revision mismatch: found='$actual_rev' expected='$expected_rev'"
  echo "Revision OK: $actual_rev"

  docker run --rm --network none --entrypoint sh "$new_img" -c 'command -v gosu >/dev/null && test -x /usr/local/bin/zkv-relay' \
    || die "gosu or /usr/local/bin/zkv-relay missing in new image"
  echo "gosu and zkv-relay OK"

  new_ep_hash="$(docker run --rm --network none --entrypoint sha256sum "$new_img" /app/entrypoint.sh 2>/dev/null | awk '{print $1}' || true)"
  old_ep_hash="$(cat "$EP_HASH_FILE" 2>/dev/null || true)"
  if [ -n "$new_ep_hash" ] && [ -n "$old_ep_hash" ] && [ "$new_ep_hash" != "$old_ep_hash" ]; then
    echo "WARNING: /app/entrypoint.sh differs from the previous image! Inspect it before continuing."
  fi

  preview_and_validate "$new_img"
  confirm_or_exit "Recreate only the validator container with this new image?"

  dc "$new_img" up -d --no-deps validator
  save_state "$new_img"
  if [ -n "$new_ep_hash" ]; then
    umask 077
    printf '%s\n' "$new_ep_hash" > "$EP_HASH_FILE"
  fi
  echo "Done. Tail logs with:"
  echo "  docker logs -f --tail 50 $C"
}

cmd_rollback() {
  load_project
  check_ready
  local mode="${1:-prev}" target_img=""
  if [ "$mode" = "env" ]; then
    target_img="$(read_env_img)"
  else
    target_img="$(read_img_var "$PREV_FILE" || read_env_img)"
  fi
  [ -n "$target_img" ] || die "No rollback image found"
  [ -n "$(dc "$target_img" ps -a -q validator)" ] || die "validator container not found"
  echo "Rollback target: $target_img"
  preview_and_validate "$target_img"
  confirm_or_exit "Roll back only the validator container to this image?"
  dc "$target_img" up -d --no-deps validator
  save_state "$target_img"
}

case "${1:-}" in
  status)   cmd_status ;;
  recreate) cmd_recreate ;;
  upgrade)  shift; cmd_upgrade "$@" ;;
  rollback) shift; cmd_rollback "$@" ;;
  *)
    echo "Usage:"
    echo "  flop-validator status"
    echo "  flop-validator recreate"
    echo "  flop-validator upgrade <image@sha256:...> <expected-revision>"
    echo "  flop-validator rollback [env]"
    exit 1
    ;;
esac
