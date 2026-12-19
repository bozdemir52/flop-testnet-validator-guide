# FLOP Testnet — Troubleshooting, Explanations, and Extra Guides

Log explanations, known issues, legacy archive-to-pruned migration, the optional Devnet rehearsal, and GitHub reply templates are kept here so the main guide stays clean. For step-by-step installation: **[README.md](README.md)**

## Table of Contents

1. [Log Glossary (Normal vs. Error)](#1-log-glossary-normal-vs-error)
2. [Known Issue #2399 (Memory capacity exceeded)](#2-known-issue-2399-memory-capacity-exceeded)
3. [Canonical Block and Committee Check](#3-canonical-block-and-committee-check)
4. [Legacy Archive to pruned-1000 Migration (0.5.0-testnet.4 and .5)](#4-legacy-archive-to-pruned-1000-migration-050-testnet4-and-5)
5. [Optional Keyless Devnet Rehearsal (Steps 1-9)](#5-optional-keyless-devnet-rehearsal-steps-1-9)
6. [GitHub Reply Templates](#6-github-reply-templates)

---

## 1. Log Glossary (Normal vs. Error)

| Log Message | Meaning | Status / Action |
| :--- | :--- | :--- |
| `Error serializing response: Error("Memory capacity exceeded")` + `da_validator: list_blob_commitments failed; backing off error=send RPC` | Known **`flop-labs/network#2399`** behavior (15 MiB limit). Can repeat as a pair every ~5 min 18 sec. | **Normal (known issue).** Do **not** raise `--rpc-max-response-size`. |
| `PoUI committee: accepted-duty eligibility is not wired; engaging stake-only bootstrap fallback` | Network-wide informational message printed at session boundaries (every `900` blocks). | **Normal.** |
| `not in committee for session X (99 members); listening for authenticated finality proof` | Node is not in the finality committee for that session and is listening for proofs. | **Normal.** |
| `completed rmc for session X` | Node actively signed finality during that session. | **Healthy.** |
| `Potential safety failure: reverting finalized block` / `Potential long-range attack` / `discarding block ... (off_finalized_chain)` / `State already discarded` | Rejecting a competing branch during short fork races to protect finalized history. | **Normal if isolated/transient.** Confirm `finalized` height keeps advancing. |
| `did not match the local ordered queue` | Temporary ordering warning during restart or catch-up. | **Normal on startup.** Should settle to `0` within minutes. |
| `producer push: 0 peers (0 targets)` | Notification that can appear around epoch transitions. | **Watch item.** Verify `completed rmc` and `Pre-sealed block` in the next epoch. |
| `New epoch X` / `Pre-sealed block` bursts and gaps | Block production clusters during active epochs and pauses when rotation moves on. | **Normal.** Confirm canonical blocks using Section 3. |

> **Note:** During the first hour after starting `v0.1.790`, CPU can exceed `200%+` with heavy disk I/O (RocksDB cache warm-up); once settled it typically drops to ~`25–40%`.

---

## 2. Known Issue #2399 (Memory capacity exceeded)

- **Symptom:** `validator` logs `Error serializing response: Error("Memory capacity exceeded")`, and `da-validator` logs `list_blob_commitments failed; backing off error=send RPC fails=...`.
- **Behavior:** Often appears with a fixed ~84–86 sec offset between the two containers and repeats roughly every ~5 min 18 sec.
- **Rule:** **Do not set or raise `--rpc-max-response-size`.** It does not affect block production or finality.

---

## 3. Canonical Block and Committee Check

Under `RPC_METHODS=safe`, `author_*` methods are disabled. Run this snippet to verify the last 5 `Pre-sealed` blocks are on the canonical chain and inspect session/committee logs (filtering out false hex-hash hits for `babe`):

```bash
C="<VALIDATOR_CONTAINER_NAME>"
PORT="$(docker port "$C" 9944 | awk -F: 'NR==1{print $2}')"

echo "--- Pre-sealed distribution (10-min buckets) ---"
docker logs "$C" 2>&1 | grep 'Pre-sealed block for proposal at' | awk '{print $1, substr($2,1,4)"0"}' | sort | uniq -c || true

echo "--- Canonical check for last 5 Pre-sealed blocks ---"
docker logs "$C" 2>&1 | grep 'Pre-sealed block for proposal at' | tail -n 5 | while read -r line; do
  num="$(sed -n 's/.*proposal at \([0-9]*\).*/\1/p' <<< "$line")"
  exp="$(sed -n 's/.*Hash now \(0x[0-9a-f]*\).*/\1/p' <<< "$line")"
  got="$(curl -s --max-time 5 -H "Content-Type: application/json" \
    -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"chain_getBlockHash\",\"params\":[$num]}" \
    "http://127.0.0.1:$PORT" | jq -r '.result // "null"')"
  [ "$got" = "$exp" ] && echo "#$num OK (canonical)" || echo "#$num -> $got"
done

echo "--- Session / committee summary ---"
docker logs "$C" 2>&1 | grep -oE 'not in committee for session [0-9]+|completed rmc for session [0-9]+' | sort -u | tail -n 15 || true

echo "--- Real consensus/keystore warnings ---"
docker logs "$C" 2>&1 \
  | grep -v -E 'blob registered|channel |force_open|Pre-sealed block|Prepared block|Starting consensus session' \
  | grep -iE '\b(babe|slot|author|propos|claim|equivoc|keystore|session key)\b' | tail -n 20 || true
```

---

## 4. Legacy Archive to pruned-1000 Migration (0.5.0-testnet.4 and .5)

> Only for **actively signing** archive validators deployed with `0.5.0-testnet.4` or `.5`. Fresh `0.5.0-testnet.6` installs should skip this section.

### `--db-cache` Note
- Hazen Dec 14–15 migration used `DB_CACHE: "2048"` and `TRIE_CACHE_SIZE: "1073741824"` (1 GiB).
- According to the unofficial `@flopnewsbot` notice, the FLOP profile raised `--db-cache` from `2048` to `4096` (~14 GiB peak on a 16 GB host — verify against official docs).
- Bare-metal hosts with 64–96 GiB RAM comfortably run `DB_CACHE: "8192"` and `TRIE_CACHE_SIZE: "4294967296"` (4 GiB).

### 4.1 Prepare the Override (Without Editing Bundle Files)

```bash
cd "$HOME/flop/validator-public-testnet"
grep -n POOL_TYPE node-entrypoint.sh || echo "no POOL_TYPE support"

mkdir -p "$HOME/flop-pruned" && chmod 700 "$HOME/flop-pruned"
awk '/^exec gosu /{print "if [ -n \"${POOL_TYPE:-}\" ]; then"; print "  set -- \"$@\" --pool-type \"$POOL_TYPE\""; print "fi"} {print}' \
  node-entrypoint.sh > "$HOME/flop-pruned/node-entrypoint.sh"
sh -n "$HOME/flop-pruned/node-entrypoint.sh"

# NOTE: Do NOT add an `image:` line (it overrides FLOP_NODE_IMAGE!)
cat > "$HOME/flop-pruned/pruned.override.yml" <<EOF
services:
  validator:
    environment:
      NODE_ROLE: validator
      RPC_METHODS: safe
      STATE_PRUNING: "1000"
      BLOCKS_PRUNING: "1000"
      POOL_TYPE: single-state
      TRIE_CACHE_SIZE: "1073741824"
      DB_CACHE: "4096"
    volumes:
      - type: bind
        source: $HOME/flop-pruned/node-entrypoint.sh
        target: /usr/local/bin/devnet-node-entrypoint.sh
        read_only: true
        bind: {create_host_path: false}
EOF
chmod 600 "$HOME/flop-pruned/pruned.override.yml"
```

*(If `node-entrypoint.sh` already supports `POOL_TYPE`, remove the `volumes:` block.)*

### 4.2 Download the Snapshot and Swap the Database

Download while the validator keeps running, verify the genesis hash, and only stop the `validator` container for ~1 minute to swap the DB:

```bash
set -euo pipefail
BASE=https://snapshots.flop.network/testnet/pruned
mkdir -p "$HOME/flop/pruned-seed" && cd "$HOME/flop/pruned-seed"
curl --fail --silent --show-error --output latest.json.tmp "$BASE/latest.json"
mv latest.json.tmp latest.json
test "$(jq -er .pruning latest.json)" = "pruned-1000"
name=$(jq -er .name latest.json)
jq -er '.parts[] | "\(.sha256)  \(.file)"' latest.json > SHA256SUMS
jq -er '.parts[] | "\(.file) \(.bytes)"' latest.json | while read -r file bytes; do
  test "$(stat -c %s "$file" 2>/dev/null || echo 0)" = "$bytes" ||
    curl --fail --location --continue-at - --output "$file" "$BASE/$name/$file"
done
sha256sum --check SHA256SUMS
mkdir -p unpack
jq -er '.parts[].file' latest.json | xargs cat | zstd -d | tar -x -C unpack
test -d unpack/full
```

```bash
cd "$HOME/flop/validator-public-testnet"
export COMPOSE_PROJECT_NAME="$(sed -n 's/^COMPOSE_PROJECT_NAME="\?\([^"]*\)"\?$/\1/p' .env)"
export COMPOSE_FILE="docker-compose.validator-join.yml:$HOME/flop-pruned/pruned.override.yml"
V=$(docker volume inspect -f '{{.Mountpoint}}' "${COMPOSE_PROJECT_NAME}_validator-data")
db="$V/chains/flop_testnet/db"

docker compose --env-file .env stop validator
sudo mv "$db/full" "$db/full.archive-backup"
sudo mv "$HOME/flop/pruned-seed/unpack/full" "$db/full"
sudo chown -R --reference="$db" "$db/full"
COMPOSE_PROFILES=signing docker compose --env-file .env up -d --no-deps validator
```

Expected: `Role: AUTHORITY`, `--state-pruning 1000`, `--blocks-pruning 1000`, `--pool-type single-state`, and **no `--rpc-max-response-size`**. After confirming `Pre-sealed block` / `completed rmc` across a full session, delete `full.archive-backup` and `pruned-seed`.

**Slow catch-up field observations (unofficial):**
- If a single `tokio-rt-worker` thread pins at `100%` around `~0.2` blocks/sec, `docker compose --env-file .env restart validator` often restores fast catch-up for 5–10 minutes.
- If partial `state_getKeys` calls from `#2399` saturate CPU, temporarily stop `da-validator`, restart `validator`, and start `da-validator` again once caught up.

---

## 5. Optional Keyless Devnet Rehearsal (Steps 1-9)

Follow these steps if you are asked to submit a keyless Devnet RPC replica sync-and-restart receipt prior to Testnet approval.

### Shared Host Resource Limits (`flop-limits.override.yml`)

```yaml
services:
  rpc:
    cpus: 4
    mem_limit: 16g
    memswap_limit: 16g
```

This section explains how to run a keyless RPC replica on live Devnet to prove network reachability, sync, and clean recovery across a restart.

---

### Devnet Step 1 — Team Registration

Form: **Validator / RPC operator application** (`github.com/flop-labs/network` issue form).

- Open one application per team and per network. If already registered, update that issue instead of opening a new one.
- For the first 50 Testnet seats, select `testnet` and `validator candidate`. You can register before the host is ready and add evidence later.
- If you also have a Devnet application, cross-link both issues under `Existing application or introduction` and keep receipts clearly separate.
- Issues are public: **never** post seeds, private keys, `account.json`, `.env`, keystores, enrollment tokens, credentials, or TLS private keys.

#### Field-by-field example

- **Issue title** (the form prefixes `operator:`):
  ```text
  operator: <your-team-name> — testnet validator candidate
  ```
- **Team ID:** `<your-team-id>`
- **Network:** `testnet`
- **Requested role:** `validator candidate`, `RPC contributor`, or `validator candidate and RPC contributor`
- **Planned capacity and host:**
  ```text
  Requested validator seats / existing FLOP seats: 1 / 0
  RPC nodes offered (active / standby): 0 / 0
  Provider / region: <provider>, <ASN>, <country / city>
  CPU / RAM / SSD capacity / OS: <CPU model> (<cores> cores / <threads> threads), <RAM> GB <ECC|non-ECC>, <disk model and layout>, <usable TB>, <OS and version>, amd64, <bandwidth>
  Public host label or P2P address (if prepared): /ip4/<YOUR_PUBLIC_IPV4>/tcp/30333/p2p/<your-peer-id>
  ```
- **Preparation stage:**

  | Option | When to choose |
  | :--- | :--- |
  | `planning a host` | Host not ready yet |
  | `syncing a keyless node` | Steps 5–6 in progress |
  | `synced; restart evidence pending` | Readiness `200`, Step 7 pending |
  | `sync and restart evidence ready` | Step 8 receipt complete |
  | `already invited to the administrator-assisted validator flow` | Only if FLOP already invited you |

- **Before submitting:** Check all three boxes only after verifying them. Keep any private host worksheet (CSV) off the public issue.

---

### Devnet Step 2 — Install Docker and Tools

Install Docker Engine from the official apt repository (do not use `curl | sh`, `snap`, or `docker.io`):

```bash
# Add Docker's official GPG key:
sudo apt update
sudo apt install ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# Add the repository to Apt sources:
sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

sudo apt update
sudo apt install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo apt install -y jq zstd tmux
```

Verify:

```bash
docker --version
docker compose version
systemctl is-active docker
```

---

### Devnet Step 3 — Download and Verify Pinned Files

Official block (gist §1). Use a fresh directory and volume; never copy validator account files here.

```bash
set -euo pipefail
mkdir -p "$HOME/flop-devnet-rpc"
cd "$HOME/flop-devnet-rpc"
files=https://gist.githubusercontent.com/sv/7c8b93f3868bc15e3b6eabe0578057e3/raw/21adaa99c601003278d1682bf937696f21d31432
for file in docker-compose.rpc.yml node-entrypoint.sh rpc_ready.py rpc-pool.env.example rpc-origin.Caddyfile; do
  curl --fail --location --output "$file" "$files/$file"
done
sha256sum --check <<'SUMS'
6487cd84d5a257659297ad7b8fdd55978e6d8327bfe029d9460645da2591345d  docker-compose.rpc.yml
7279e81c0d6de4b6c59733b64132f929b8b7dd5825b8f37433d09940a93f983d  node-entrypoint.sh
6a066b7540628c7db4f455d7bfd2540db54355a4c0a2959d97032b76bcf641cd  rpc_ready.py
4f7295735f75b5a7b4c0babe3be4b0eef687decab99ba1612f91ee6f3b04d1bb  rpc-pool.env.example
e184d4f38f054dbe7947efde4d85e6a8964f02e594666ad42b9216dd98a4b2d5  rpc-origin.Caddyfile
SUMS
curl --fail --location --output chain.raw.json \
  https://explorer.devnet.flop.network/validator-downloads/flop_devnet_ts-99c172c095340ace.raw.json
printf '%s  %s\n' \
  3b213c38e7678285bc38fbdfded5dbe3d6acbd16e836b14aaaeef2f6ae1cd16e \
  chain.raw.json | sha256sum --check
cp -n rpc-pool.env.example rpc-pool.env
```

Every line must print `OK`. Stop if any check fails. **Never edit `docker-compose.rpc.yml`**; place shared-host resource caps in a separate override file (see **Shared Host Resource Limits** above).

---

### Devnet Step 4 — Configure `rpc-pool.env`

```bash
cd "$HOME/flop-devnet-rpc"
ip -4 -brief addr show     # local interface address for HOST_IP
nano rpc-pool.env
```

Edit only these two lines (keep `RPC_BIND_IP=127.0.0.1` and `PROMETHEUS_BIND_IP=127.0.0.1` unchanged):

```ini
HOST_IP=<HOST_INTERFACE_IPV4>
PUBLIC_ADDR=/ip4/<YOUR_PUBLIC_IPV4>/tcp/30333
```

Review changes:

```bash
diff rpc-pool.env.example rpc-pool.env
```

The template sets `COMPOSE_PROJECT_NAME=flop-devnet-rpc-pool`, so the volume is `flop-devnet-rpc-pool_rpc-data`.

---

### Devnet Step 5 — Start the Node

```bash
docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml config --quiet
docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml up -d
docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml logs --tail=80 rpc
curl --fail http://127.0.0.1:9619/ready
```

Readiness returns `HTTP 503` while syncing. Never run `down -v` on data you want to keep. Genesis sync takes ~3 hours.

---

### Devnet Step 6 — Seed from Official FLOP Snapshot (Optional)

For `archive` mode (`STATE_PRUNING=archive`) only. Inspect the latest size first:

```bash
curl -fsS https://snapshots.flop.network/devnet-ts/archive/latest.json \
  | jq '{name, genesis_hash, finalized_at_least, total_bytes, parts: (.parts | length)}'
```

Start the node once (Step 5) so the volume and `node_key.dat` exist, then run the official block inside a subshell:

```bash
set -euo pipefail
cd "$HOME/flop-devnet-rpc"
BASE=https://snapshots.flop.network/devnet-ts/archive
GENESIS=0x99c172c095340ace980631f9123544c6bebd4839f3437e463533422d8be2d631
mkdir -p seed && cd seed
test -s latest.json || {
  curl --fail --silent --show-error --output latest.json.tmp "$BASE/latest.json"
  mv latest.json.tmp latest.json
}
test "$(jq -er .genesis_hash latest.json)" = "$GENESIS"
name=$(jq -er .name latest.json)
jq -er '.parts[] | "\(.sha256)  \(.file)"' latest.json > SHA256SUMS
jq -er '.parts[] | "\(.file) \(.bytes)"' latest.json | while read -r file bytes; do
  test "$(stat -c %s "$file" 2>/dev/null || echo 0)" = "$bytes" ||
    curl --fail --location --continue-at - --output "$file" "$BASE/$name/$file"
done
sha256sum --check SHA256SUMS
mkdir unpack
jq -er '.parts[].file' latest.json | xargs cat | zstd -d | tar -x -C unpack
test -d unpack/full
```

Swap the DB while stopped (`/data/node_key.dat` and `network/` remain intact, so peer ID does not change):

```bash
cd "$HOME/flop-devnet-rpc"
dc() { docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml "$@"; }
dc stop
data=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Source}}{{end}}{{end}}' "$(dc ps -aq rpc)")
db="$data/chains/flop_devnet_ts/db"
sudo test -d "$db"
sudo mv "$db/full" "$db/full.from-genesis"
sudo mv seed/unpack/full "$db/full"
sudo chown -R --reference="$db" "$db/full"
dc up -d
dc logs --tail=40 rpc
```

Clean up once readiness returns `200`:

```bash
curl --fail http://127.0.0.1:9619/ready && rm -rf "$HOME/flop-devnet-rpc/seed" && sudo rm -rf "${db:?}/full.from-genesis"
```

---

### Devnet Step 7 — Sync and Restart Evidence

Open a single subshell inside `tmux`:

```bash
tmux new -s flop-evidence
cd "$HOME/flop-devnet-rpc"
bash
```

Observation 1, wait 60 seconds, Observation 2, and restart:

```bash
set -euo pipefail
rpc() {
  curl --fail --silent --show-error --max-time 15 "$1" \
    -H 'Content-Type: application/json' \
    --data "$(jq -cn --arg method "$2" --argjson params "$3" \
      '{jsonrpc:"2.0",id:1,method:$method,params:$params}')" | jq -er '.result'
}
LOCAL=http://127.0.0.1:9944/
FLOP=https://rpc.devnet.flop.network/
GENESIS=0x99c172c095340ace980631f9123544c6bebd4839f3437e463533422d8be2d631
finalized_height() {
  local head params hex
  head=$(rpc "$1" chain_getFinalizedHead '[]')
  params=$(jq -cn --arg head "$head" '[$head]')
  hex=$(rpc "$1" chain_getHeader "$params" | jq -er .number)
  printf '%d\n' "$hex"
}
observe() {
  local local_height reference_height common_height local_hash reference_hash
  test "$(rpc "$LOCAL" chain_getBlockHash '[0]')" = "$GENESIS"
  test "$(rpc "$FLOP" chain_getBlockHash '[0]')" = "$GENESIS"
  curl --fail --silent --show-error --max-time 5 http://127.0.0.1:9619/ready
  local_height=$(finalized_height "$LOCAL")
  reference_height=$(finalized_height "$FLOP")
  common_height=$local_height
  if (( reference_height < common_height )); then common_height=$reference_height; fi
  local_hash=$(rpc "$LOCAL" chain_getBlockHash "[$common_height]")
  reference_hash=$(rpc "$FLOP" chain_getBlockHash "[$common_height]")
  test "$local_hash" = "$reference_hash"
  printf '\nUTC=%s local_finalized=%s reference_finalized=%s common_height=%s hash=%s peer=%s\n' \
    "$(date -u +%FT%TZ)" "$local_height" "$reference_height" "$common_height" \
    "$local_hash" "$(rpc "$LOCAL" system_localPeerId '[]')"
}
peer_before=$(rpc "$LOCAL" system_localPeerId '[]')
observe
sleep 60
observe
docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml restart rpc ready
```

Wait until readiness recovers, then verify in the same shell:

```bash
until curl -fsS --max-time 5 http://127.0.0.1:9619/ready >/dev/null 2>&1; do sleep 10; done; date -u +%FT%TZ
observe
test "$(rpc "$LOCAL" system_localPeerId '[]')" = "$peer_before"
```

---

### Devnet Step 8 — Collect Evidence

Run in the same shell with five common finalized heights:

```bash
for h in <H1> <H2> <H3> <H4> <H5>; do
  l=$(rpc "$LOCAL" chain_getBlockHash "[$h]"); r=$(rpc "$FLOP" chain_getBlockHash "[$h]")
  [ "$l" = "$r" ] && echo "#$h $l" || echo "#$h MISMATCH local=$l reference=$r"
done; date -u +%FT%TZ

cid=$(docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml ps -q rpc)
docker inspect -f '{{.Config.Image}}' "$cid"
docker image inspect -f '{{join .RepoDigests "\n"}}' "$(docker inspect -f '{{.Image}}' "$cid")"
sha256sum chain.raw.json
rpc "$LOCAL" system_localPeerId '[]'
docker inspect -f '{{.Name}} created={{.Created}} restarts={{.RestartCount}}' "$cid"
docker volume inspect -f '{{.Name}} created={{.CreatedAt}} project={{index .Labels "com.docker.compose.project"}}' flop-devnet-rpc-pool_rpc-data
command -v tailscale || echo "no tailscale binary"
systemctl is-active tailscaled 2>/dev/null || true
ip link show tailscale0 2>/dev/null || echo "no tailscale0 interface"
sudo ss -ltnp | grep -E ':(30333|9944|9615|9619)\b'
```

From another machine:

```bash
nc -vz -w5 <YOUR_PUBLIC_IPV4> 30333   # must succeed
nc -vz -w5 <YOUR_PUBLIC_IPV4> 9944    # must fail
nc -vz -w5 <YOUR_PUBLIC_IPV4> 9619    # must fail
nc -vz -w5 <YOUR_PUBLIC_IPV4> 9615    # must fail
```

#### Receipt template

```text
DEVNET receipt (keyless Devnet RPC replica; Devnet and Testnet receipts are kept distinct)

Guide revision: gist sv/7c8b93f3868bc15e3b6eabe0578057e3 (gist version 159431e6f06bb0f33d9a5a747cac906ba5861cef); setup files pinned to revision 21adaa99c601003278d1682bf937696f21d31432, all five sha256 checks OK
Running node image digest: ghcr.io/flop-labs/flop-core/node-devnet@sha256:<running digest from docker inspect>
Chain spec SHA-256: <sha256sum chain.raw.json> (flop_devnet_ts-99c172c095340ace.raw.json)
Expected genesis: 0x99c172c095340ace980631f9123544c6bebd4839f3437e463533422d8be2d631 (returned by the local node and https://rpc.devnet.flop.network/ in every observation)
Advertised public P2P multiaddress: /ip4/<YOUR_PUBLIC_IPV4>/tcp/30333/p2p/<your-peer-id>
Peer ID: <your-peer-id>
No Tailscale on this keyless host: <confirmed: no tailscale binary, tailscaled inactive, no tailscale0 interface>
Exposure: RPC 9944, readiness 9619 and metrics 9615 bound to 127.0.0.1 only; only TCP 30333 is public (external check: <30333 accepts connections; 9944/9619/9615 not reachable>)
Same Compose project and volume retained: project flop-devnet-rpc-pool, volume flop-devnet-rpc-pool_rpc-data (created <UTC>), same container across "docker compose restart rpc ready"; no down, no volume change
Start: <official FLOP snapshot devnet-ts/archive <snapshot name> (genesis_hash matched, part sizes and sha256 matched) | sync from genesis>

Observation 1: UTC=<>, readiness=200, local_finalized=<>, reference_finalized=<>, common_height=<>, hash=<full hash> (local = reference)
Observation 2 (+60 s): UTC=<>, readiness=200, local_finalized=<>, reference_finalized=<>, common_height=<>, hash=<full hash> (local = reference)
Restart: docker compose restart rpc ready at <UTC>; readiness 200 again at <UTC>
After restart: UTC=<>, readiness=200, local_finalized=<>, reference_finalized=<>, common_height=<>, hash=<full hash> (local = reference), Peer ID unchanged (<your-peer-id>)

Five full block hashes (local node and https://rpc.devnet.flop.network/ identical; checked <UTC>):
#<H1> <full hash>
#<H2> <full hash>
#<H3> <full hash>
#<H4> <full hash>
#<H5> <full hash>

Host: <provider>, <ASN>; <CPU model> (<cores> cores / <threads> threads); <RAM> GB <ECC|non-ECC>; <disk model and layout>, <usable TB> (<used> used, <free> free); FLOP Devnet archive DB <size>; <OS and version>, amd64; <bandwidth>
Public SS58 address: none (keyless RPC replica; no account or session keys created; prepared only after the signed kit / signing handoff)
```

---

### Devnet Step 9 — Submit Receipt and Issue Labels

1. Update the issue body (`Preparation stage`: `sync and restart evidence ready`).
2. Post the exact same receipt **as a comment** (editing an issue body does not trigger notifications):
   ```text
   **Devnet receipt — keyless sync and restart evidence (<your-team-id>, host 1 of 1)**
   ```
3. Optionally post a ~24-hour follow-up comment (restart count, peer ID, fresh observation, archive DB growth).

| Label | Meaning |
| :--- | :--- |
| `status:intake` | Recorded, waiting for review or cohort assignment. |
| `status:needs-info` | Missing info requested; reply in the thread. |
| `intake:sync-qualified` | Verified artifact, reachable P2P, advancing finality, and restart on the same volume. **Not a seat grant by itself.** |
| `intake:rpc-active` | Separate keyless RPC origin qualified for the pool (mTLS, archive, WS). |
| `intake:validator-active` | Explicit signing invite, approved version and DA routes, finalized registration, and active authority set membership. |

---

### Devnet Useful Commands and Cleanup

```bash
cd "$HOME/flop-devnet-rpc"
dc() { docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml "$@"; }
rpc() {
  curl --fail --silent --show-error --max-time 15 "$1" \
    -H 'Content-Type: application/json' \
    --data "$(jq -cn --arg method "$2" --argjson params "$3" \
      '{jsonrpc:"2.0",id:1,method:$method,params:$params}')" | jq -er '.result'
}

dc ps
dc logs -f --tail=100 rpc
docker stats --no-stream $(dc ps -q)
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9619/ready
rpc http://127.0.0.1:9944/ system_localPeerId '[]'
rpc http://127.0.0.1:9944/ system_health '[]'
sudo du -sh "$(docker volume inspect -f '{{.Mountpoint}}' flop-devnet-rpc-pool_rpc-data)"
df -h /
dc restart rpc ready
```

To remove the rehearsal completely (**WARNING:** `down -v` deletes the volume and `node_key.dat`):

```bash
cd "$HOME/flop-devnet-rpc"
docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml down -v
rm -rf "$HOME/flop-devnet-rpc"
docker rmi ghcr.io/flop-labs/flop-core/node-devnet@sha256:84498fd73db2464eb13088ab34d369ddf7cddd22a45c810d140c9ff8ec16c91d
```

---

## 6. GitHub Reply Templates

### Active `v0.1.790` confirmation

```text
Thanks for the update! The node is already upgraded to v0.1.790 (1.1.0-f3dd51e8469) with the validator and both DA containers running. External reachability is verified for both our P2P port (TCP <P2P_PORT>) and DA ingress (TCP 7001, returning HTTP 404).
```

### Fresh `0.5.0-testnet.6` join `awaiting_funding` notice

```text
Phase: awaiting_funding (synced)
Validator SS58: <SS58_ADDRESS>
Peer ID: <NEW_PEER_ID>
P2P multiaddress: /ip4/<PUBLIC_IPV4>/tcp/<P2P_PORT>/p2p/<NEW_PEER_ID>
```
