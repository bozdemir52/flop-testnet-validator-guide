# FLOP Testnet Validator Guide (v2.0)

A sequential, copy-paste-ready guide for deploying, fast-syncing, and operating a **`0.5.0-testnet.6`** (`pruned-1000`, `node-testnet:v0.1.790`) validator on the FLOP Network Testnet (`flop_testnet`).

> **Sources & Authority:** Combines the [HazenNetworkSolutions](https://hazennetworksolutions.com) base guide (December 4, 2026) with December 2026 field and release updates (`0.5.0-testnet.6`, `v0.1.790`, `#4038`, `#2399`, `v0.1.713+` faucet requirement, inference fee claiming, and on-chain identity). Official docs (`JOIN.md`, `OPERATOR-INTAKE.md`, `docs.flop.network`) are always authoritative.
>
> **Looking for log explanations, `#2399`, legacy archive-to-pruned migration, or the optional Devnet rehearsal?**
> To keep the main setup clean, all of those live in a separate file: **[TROUBLESHOOTING.md](TROUBLESHOOTING.md)**

---

## Key Highlights

- **Native `pruned-1000`:** `0.5.0-testnet.6` runs pruned out of the box (~40 GB DB; legacy archive mode grew ~65–71 GiB/day).
- **Fast Sync (`#4038`):** Skip multi-day genesis sync using the official ~52 GB `pruned-1000` snapshot.
- **Faucet Compliant (`v0.1.713+`):** Ships with `v0.1.790` (`1.1.0-f3dd51e8469`), meeting the sponsored funding requirement.
- **Safe Upgrades:** Single-file helper script ([flop-validator.sh](flop-validator.sh)) with `@sha256` digest and OCI revision checks.
- **Log & Port Protection:** Docker `json-file` rotation (`100m × 3`) plus external Linux and Windows PowerShell port checks.
- **Rewards & Identity:** Documented `validators.claim_inference_fees` and `identity.set_identity` workflow with dry-run verification.

---

## Table of Contents

1. [System Requirements](#1-system-requirements)
2. [Ports and Network Details](#2-ports-and-network-details)
3. [Install Docker and Base Tools](#3-install-docker-and-base-tools)
4. [Team Application and Existing Node Check](#4-team-application-and-existing-node-check)
5. [Install Node.js 24 and FLOP CLI](#5-install-nodejs-24-and-flop-cli)
6. [Download and Verify the Signing Bundle (`0.5.0-testnet.6`)](#6-download-and-verify-the-signing-bundle-050-testnet6)
7. [Start the Join Flow](#7-start-the-join-flow)
8. [Fast Sync (#4038 Snapshot, Optional)](#8-fast-sync-4038-snapshot-optional)
9. [Sponsored Funding Request (`awaiting_funding`)](#9-sponsored-funding-request-awaiting_funding)
10. [External Port and DA Path Checks](#10-external-port-and-da-path-checks)
11. [Promotion and Health Verification](#11-promotion-and-health-verification)
12. [Log Rotation and Resource Monitoring](#12-log-rotation-and-resource-monitoring)
13. [Management and Safe Upgrades (`flop-validator.sh`)](#13-management-and-safe-upgrades-flop-validatorsh)
14. [Backups](#14-backups)
15. [Rewards, Stake, Claiming Inference Fees, and On-Chain Identity](#15-rewards-stake-claiming-inference-fees-and-on-chain-identity)
16. [Reference Paths and Official Links](#16-reference-paths-and-official-links)

---

## 1. System Requirements

| Component | `docs.flop.network` (Prep Kit) | `flop.finance/testnet` (Recommended) |
| :--- | :--- | :--- |
| Operating System | Linux `amd64` (Ubuntu 24.04 LTS recommended) | Linux `amd64` |
| CPU | 3.4 GHz+ 8 physical cores | 8+ cores |
| RAM | 32 GB ECC (64 GB recommended) | 64 GB |
| Storage | 4 TB enterprise NVMe | 4 TB NVMe (2 TB minimum) |
| Network | 1 Gbps symmetric | 1 Gbps redundant |
| Software | Node.js 24+, Docker Engine 28+, Compose v2, `flock` | `jq`, `zstd`, `tmux` |

- **Pruned disk / RAM observation (December 19, 2026):** Live `pruned-1000` validators show `validator-data` around **40 GB**, `da-data` around **5.3 GB**, and roughly **16–23 GiB** RAM usage with `--db-cache 8192` + `--trie-cache-size 4 GiB`.
- **Shell tip:** Run blocks containing `set -euo pipefail` inside a subshell (`bash` → paste → `exit`) or `tmux` rather than directly in your login SSH shell.

---

## 2. Ports and Network Details

### Ports

| Port | Service | Exposure |
| :--- | :--- | :--- |
| `30333/TCP` *(or custom mapping, e.g., `30334`)* | P2P | **Public** |
| `7001/TCP` | Filtered DA ingress (`/shard/` and `/blob/` only) | **Public** (root and `/health` → HTTP `404`) |
| `9944/TCP` | Node RPC | `127.0.0.1` only |
| `9615/TCP` | Prometheus metrics | `127.0.0.1` only |
| `7000/TCP` | Raw DA | Private (container-internal) |

> If port `30333` is already in use on the same host, map another host port (e.g., `30334->30333/tcp`) and inform the FLOP team. Docker port publishing can bypass `ufw`, so always test reachability from a **different machine**.

### Testnet Details

| Field | Value |
| :--- | :--- |
| Chain ID | `flop_testnet` |
| WebSocket RPC | `wss://testnet.flop.network/` |
| Genesis | `0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800` |
| Sealed raw spec SHA-256 | `485ecb44635609ab261ea3002c3c9fdc7a5dab38caf28a86f654cadf443893be` (`flop_testnet-918abd58fb16306b.raw.json`) |
| Bootnodes | `/dns4/boot-eu-1.testnet.flop.network/tcp/30333/p2p/12D3KooWDAiKaoMzEWHJBaRuGcgfdZCv4YH8MeH893p5rvXbPCmy`<br>`/dns4/boot-sg-1.testnet.flop.network/tcp/30333/p2p/12D3KooWDjyav9hUeEmcYwr1XZ3AG8XtohQQDegW2cBYWsz6HSSR` |
| Current signing bundle | `validator-public-testnet-0.5.0-testnet.6` (native `pruned-1000`, `node-testnet:v0.1.790`) |
| Current node image (`v0.1.790`) | `ghcr.io/flop-labs/flop-core/node-testnet:v0.1.790@sha256:c470c3ee0bf6375d3388cf5b9f686bc9436ef0d991b8d127ab668749a40cf222` (`1.1.0-f3dd51e8469`) |
| Pruned snapshots | `https://snapshots.flop.network/testnet/pruned/latest.json` |
| Explorer / Releases | `https://testnet.flopscan.io` · `https://github.com/flop-labs/network/releases` |

---

## 3. Install Docker and Base Tools

Install Docker Engine from the official apt repository (do not use `curl | sh`, `snap`, or `docker.io`):

```bash
sudo apt update
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo apt install -y jq zstd tmux util-linux
```

Verify:

```bash
docker --version && docker compose version && systemctl is-active docker
```

---

## 4. Team Application and Existing Node Check

1. Open the **Validator / RPC operator application** issue form on `github.com/flop-labs/network` once per team and network (`testnet` + `validator candidate`).
2. **Never** post seeds, private keys, `account.json`, `.env`, keystores, or tokens in issues.
3. Do not generate keys manually before FLOP approves your seat — `join` generates them automatically.
4. *(Optional)* If you are asked to submit a keyless **Devnet rehearsal** (Steps 1–9), follow [TROUBLESHOOTING.md — Devnet Rehearsal](TROUBLESHOOTING.md#5-optional-keyless-devnet-rehearsal-steps-1-9).

If an older observer or replica is already occupying port `30333` on the signing host, stop it first (do not delete its volumes until sync finishes — they can serve as `#4038` Source A):

```bash
# If the prep-kit Testnet observer is running
docker rm -f flop-testnet-observer 2>/dev/null || true

# If the Devnet replica is on the same host
[ -d "$HOME/flop-devnet-rpc" ] && (cd "$HOME/flop-devnet-rpc" && docker compose --env-file rpc-pool.env -f docker-compose.rpc.yml down)
```

---

## 5. Install Node.js 24 and FLOP CLI

Use the same OS user for Docker, account files, and the join service.

```bash
# Node.js 24
base=https://nodejs.org/dist/latest-v24.x
cd /tmp
curl -fsSLO "$base/SHASUMS256.txt"
file=$(grep -o 'node-v24[^ ]*-linux-x64\.tar\.xz' SHASUMS256.txt)
curl -fsSLO "$base/$file"
grep " $file\$" SHASUMS256.txt | sha256sum -c -
sudo mkdir -p /opt/node && sudo tar -xJf "$file" -C /opt/node
export PATH="/opt/node/${file%.tar.xz}/bin:$PATH"
node --version

# FLOP CLI (use the version specified in 0.5.0-testnet.6 JOIN.md or by the team; legacy example: 0.10.4)
CLI_VER="<CLI_VERSION_FROM_JOIN_MD>"
validator_cli_prefix="$HOME/.local/share/flop-cli/${CLI_VER}"
npm install --prefix "$validator_cli_prefix" "@flop-labs/cli@${CLI_VER}"
export PATH="$validator_cli_prefix/node_modules/.bin:$PATH"
flop --version

# Enable systemd user linger (export XDG_RUNTIME_DIR if you hit a bus error over root SSH)
loginctl enable-linger "$(id -un)"
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
```

> The join service records absolute paths to Node, the CLI, and the bundle directory — do not move or delete them while it is running.

---

## 6. Download and Verify the Signing Bundle (`0.5.0-testnet.6`)

Use the official `validator-public-testnet-0.5.0-testnet.6` download URL from `github.com/flop-labs/network/releases` or your application issue:

```bash
REL="<OFFICIAL_RELEASE_DOWNLOAD_URL>"
B="validator-public-testnet-0.5.0-testnet.6.tar.gz"

mkdir -p "$HOME/flop-dl" && cd "$HOME/flop-dl"
curl -fsSLO "$REL/$B"
curl -fsSLO "$REL/$B.sha256"
sha256sum -c "$B.sha256"

install -d -m 700 "$HOME/flop"
tar -xzf "$HOME/flop-dl/$B" -C "$HOME/flop"
cd "$HOME/flop/validator-public-testnet"
sha256sum -c SHA256SUMS
```

Every line must return `OK`, and the `chain.raw.json` SHA-256 must match `485ecb44635609ab261ea3002c3c9fdc7a5dab38caf28a86f654cadf443893be`.

> **Important:** Keep one bundle directory per validator, never extract a newer release over an existing directory, and do not edit `.env`.
>
> **Unfunded `.4`/`.5` bundles:** The faucet requires `v0.1.713+`. Stop the old service/containers, extract `.6` into a **fresh directory**, and append `--account-file <OLD_DIR>/account.json` to the command in Step 7 (**do not copy the old archive DB**). If you already operate an **actively signing** archive validator, skip this and follow [TROUBLESHOOTING.md — Legacy Archive Migration](TROUBLESHOOTING.md#4-legacy-archive-to-pruned-1000-migration-050-testnet4-and-5).

---

## 7. Start the Join Flow

```bash
cd "$HOME/flop/validator-public-testnet"
umask 077
flop validator join \
  --network testnet \
  --bundle "$HOME/flop/validator-public-testnet" \
  --public-ip <YOUR_PUBLIC_IPV4> \
  --application flop-labs/network#<YOUR_ISSUE_NUMBER> \
  --background 2>&1 | tee "$HOME/flop/join-$(date -u +%Y%m%dT%H%M%SZ).log"
```

Track status and phase:

```bash
cd "$HOME/flop/validator-public-testnet"
jq '{phase, failedStep, errorClass, updatedAt}' .join-status.json
systemctl --user status <SERVICE_NAME> --no-pager
```

| Phase | Meaning |
| :--- | :--- |
| `prepared` | Node started and syncing (`#4038` applies only in this phase). |
| `awaiting_funding` | Sync complete; awaiting stake/fee funding (Step 9). |
| `registering` / `awaiting_finalization` | Session keys generated; registration finalizing on-chain. |
| `ready_for_promotion` | Registration finalized. Join unit exits (`inactive (dead)` is expected); node + DA stay up. |
| `retry_pending` | Transient failure; the service retries automatically. |
| `blocked` | FLOP team action needed. Do not force-reset — comment on your issue. |

### RPC Helper Function

Docker's assigned host RPC port can change on container recreate, so read it dynamically each time:

```bash
cd "$HOME/flop/validator-public-testnet"
export COMPOSE_FILE=docker-compose.validator-join.yml
export COMPOSE_PROJECT_NAME="$(sed -n 's/^COMPOSE_PROJECT_NAME="\?\([^"]*\)"\?$/\1/p' .env)"
rpc="http://$(docker compose --env-file .env port validator 9944)"
call() { curl -s -H 'content-type: application/json' \
  -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":${2:-[]}}" "$rpc" | jq -c .result; }

jq -r .address .join-status.json   # validator SS58
call system_localPeerId            # P2P peer ID
call system_version                # expected: 1.1.0-f3dd51e8469
```

---

## 8. Fast Sync (#4038 Snapshot, Optional)

You may skip multi-day genesis sync only when **all three conditions** hold:
1. Bundle is **`0.5.0-testnet.6`** (`STATE_PRUNING: "1000"`).
2. `jq -r .phase .join-status.json` outputs **`prepared`**.
3. Disk has enough free space for the ~52 GB download plus unpacked DB. *(Never copy `keystore/`, `network/`, or `node_key.dat` from another node.)*

### 8.1 Download or Copy the Snapshot (Source A or B)

**Source A — Existing local `pruned-1000` observer volume (fastest):**

```bash
( set -eu
  volume=flop-testnet-data
  test -z "$(docker ps -q --filter "volume=$volume")" || { echo 'stop the observer first' >&2; exit 1; }
  from="$(docker volume inspect -f '{{.Mountpoint}}' "$volume")/chains/flop_testnet/db/full"
  sudo test -d "$from"
  test ! -e seed/unpack/full
  mkdir -p seed/unpack
  sudo cp -a "$from" seed/unpack/full
)
```

**Source B — Official FLOP `pruned-1000` snapshot (~52 GB, resumable):**

```bash
curl -s https://snapshots.flop.network/testnet/pruned/latest.json | jq '{name, finalized_at_least, total_bytes}'

( set -eu
  BASE=https://snapshots.flop.network/testnet/pruned
  GENESIS=0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800
  mkdir -p seed && cd seed
  test ! -e unpack/full
  test -s latest.json || {
    curl --fail --silent --show-error --output latest.json.tmp "$BASE/latest.json"
    mv latest.json.tmp latest.json
  }
  test "$(jq -er .genesis_hash latest.json)" = "$GENESIS"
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
)
```

### 8.2 Swap the Database

Replace `SERVICE_NAME` with the systemd user unit printed by `flop validator join` (aborts unless `startedSigning == false`):

```bash
( set -eu
  service=SERVICE_NAME
  test -d seed/unpack/full
  grep -q 'STATE_PRUNING: "1000"' docker-compose.validator-join.yml || { echo 'archive bundle: abort' >&2; exit 1; }
  COMPOSE_PROJECT_NAME="$(sed -n 's/^COMPOSE_PROJECT_NAME="\?\([^"]*\)"\?$/\1/p' .env)"
  export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:?not a validator bundle directory}"
  export COMPOSE_FILE=docker-compose.validator-join.yml
  data=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Source}}{{end}}{{end}}' "$(docker compose --env-file .env ps -aq validator)")
  db="$data/chains/flop_testnet/db"
  sudo test -d "$db/full"
  sudo test ! -e "$db/full.from-genesis"
  systemctl --user stop "$service"
  if ! jq -e '.network == "testnet" and .startedSigning == false' .join-request.json >/dev/null ||
     [ -e .validator-join.json ]; then
    systemctl --user start "$service"
    echo 'already started signing: keep DB' >&2; exit 1
  fi
  docker compose --env-file .env stop validator
  sudo mv "$db/full" "$db/full.from-genesis"
  sudo mv seed/unpack/full "$db/full"
  sudo chown -R --reference="$db" "$db/full"
  systemctl --user start "$service"
)
```

Once synced and in `awaiting_funding`, reclaim **50+ GB** by deleting `seed/` and `full.from-genesis` with `sudo rm -rf`, then comment your `phase`, validator SS58, peer ID, and P2P multiaddress on your application issue. *(To roll back if startup fails, rename `full.from-genesis` back to `full` and restart the service.)*

---

## 9. Sponsored Funding Request (`awaiting_funding`)

Run only after FLOP approves your issue and the phase is `awaiting_funding`.

> **WARNING:** Do not self-fund or self-register the account; doing so permanently closes the sponsored path.

```bash
cd "$HOME/flop/validator-public-testnet"
sha256sum -c SHA256SUMS
docker pull ghcr.io/flop-labs/flop-core/cli:stable
CLI_IMAGE=$(docker image inspect --format '{{index .RepoDigests 0}}' ghcr.io/flop-labs/flop-core/cli:stable)

# 1. Dry run (sends nothing)
docker run --rm --network none \
  -e FLOP_NETWORK=testnet -e SPONSOR_ROLE=validator -e DRY_RUN=1 \
  -v "$PWD/account.json:/work/account.json:ro" \
  -v "$PWD/sponsor-request.mjs:/app/sponsor-request.mjs:ro" \
  --entrypoint node "$CLI_IMAGE" \
  /app/sponsor-request.mjs https://faucet.flop.network /work/account.json

# 2. Live request (RUN ONLY ONCE!)
docker run --rm \
  -e FLOP_NETWORK=testnet -e SPONSOR_ROLE=validator \
  -v "$PWD/account.json:/work/account.json:ro" \
  -v "$PWD/sponsor-request.mjs:/app/sponsor-request.mjs:ro" \
  --entrypoint node "$CLI_IMAGE" \
  /app/sponsor-request.mjs https://faucet.flop.network /work/account.json
```

Expected response: `<address> 200 {...}` (`"success": true`, both `stake` and `ops` → `"state": "settled"`). On `403/409/422/429/503`, do not retry — report the response on your issue.

---

## 10. External Port and DA Path Checks

Check local listeners inside the host:

```bash
ss -tlnp | grep -E ':(30333|30334|7001)\b'
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | grep flop
```

**From another machine — Linux / macOS:**

```bash
H=<YOUR_PUBLIC_IPV4>
P2P=30333   # change to your mapped host port if custom, e.g. 30334
nc -zv -w5 "$H" "$P2P"                                            # must succeed
nc -zv -w5 "$H" 7001                                              # must succeed
curl -s -o /dev/null -w '%{http_code}\n' "http://$H:7001/health"  # expect 404
for p in 7000 9944 9615; do nc -zv -w5 "$H" "$p"; done            # must all fail/refuse
```

**From another machine — Windows PowerShell** *(run each line separately; use `curl.exe` for real curl)*:

```powershell
Test-NetConnection <YOUR_PUBLIC_IPV4> -Port 30333
Test-NetConnection <YOUR_PUBLIC_IPV4> -Port 7001
curl.exe -sS -o NUL -w "DA HTTP: %{http_code}`n" --max-time 5 http://<YOUR_PUBLIC_IPV4>:7001/
```

Expected: `TcpTestSucceeded : True` for both `Test-NetConnection` calls, and **`404`** for DA HTTP.

---

## 11. Promotion and Health Verification

FLOP promotes your node during a session boundary. Verify once active:

- **Explorer:** `https://testnet.flopscan.io/validators/<YOUR_SS58>` → `Active Validator`
- **Containers and RPC:**

```bash
docker compose --env-file .env ps   # validator, da-validator, da-ingress all Up
call chain_getBlockHash '[0]'       # 0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800
call system_health                  # peers > 0, isSyncing: false
call chain_getFinalizedHead; sleep 30; call chain_getFinalizedHead   # hash must advance
docker compose --env-file .env logs --since 2h validator | grep 'Pre-sealed block for proposal at' | tail -3
```

---

## 12. Log Rotation and Resource Monitoring

Prevent logs from filling the disk by adding rotation in `/etc/docker/daemon.json` (`300 MB` max per container):

```json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "100m",
    "max-file": "3"
  }
}
```

Verify config and inspect resource usage:

```bash
docker inspect -f '{{json .HostConfig.LogConfig}}' "${COMPOSE_PROJECT_NAME}-validator-1"
docker stats --no-stream $(docker ps -q --filter name=flop)
sudo du -sh "/var/lib/docker/volumes/${COMPOSE_PROJECT_NAME}_"* 2>/dev/null
free -h && df -h /
```

> With rotation enabled, `docker logs --since 18h` may only cover the last ~1–2 hours of logs — that is normal. For explanations of common warnings and log messages, see **[TROUBLESHOOTING.md](TROUBLESHOOTING.md)**.

---

## 13. Management and Safe Upgrades (`flop-validator.sh`)

Never re-run `flop validator join` for upgrades. The included [flop-validator.sh](flop-validator.sh) script enforces `@sha256` digest pinning, OCI revision checks, `#2399` safety checks, and rollback (works on both native `0.5.0-testnet.6` and legacy override setups):

```bash
# Install (if using custom directories, set FLOP_BUNDLE_DIR / FLOP_PRUNED_DIR in /etc/default/flop-validator)
sudo install -m 755 flop-validator.sh /usr/local/bin/flop-validator
bash -n /usr/local/bin/flop-validator

# Record the current active image digest once
PRUNED_DIR="${FLOP_PRUNED_DIR:-$HOME/flop-pruned}"
mkdir -p "$PRUNED_DIR" && chmod 700 "$PRUNED_DIR"
CUR_IMG="ghcr.io/flop-labs/flop-core/node-testnet:v0.1.790@sha256:c470c3ee0bf6375d3388cf5b9f686bc9436ef0d991b8d127ab668749a40cf222"
umask 077
printf 'ACTIVE_FLOP_NODE_IMAGE="%s"\n' "$CUR_IMG" > "$PRUNED_DIR/current-image.env"
```

| Action | Command |
| :--- | :--- |
| Status, flags, RPC, `best`/`finalized`, CPU/RAM | `flop-validator status` |
| Safely recreate only the `validator` container | `flop-validator recreate` |
| Upgrade with digest + OCI revision verification | `flop-validator upgrade <image@sha256:...> <revision>` |
| Roll back to previous image (or `.env` baseline) | `flop-validator rollback` *(or `rollback env`)* |

---

## 14. Backups

Do not back up `chains/flop_testnet/db/`. Store the account, join journal, `keystore`, `node_key.dat`, and `da-data` encrypted and offline:

```bash
cd "$HOME/flop/validator-public-testnet"
P="$(sed -n 's/^COMPOSE_PROJECT_NAME="\?\([^"]*\)"\?$/\1/p' .env)"
V=$(docker volume inspect -f '{{.Mountpoint}}' "${P}_validator-data")
D=$(docker volume inspect -f '{{.Mountpoint}}' "${P}_da-data")
umask 077
sudo tar -czf "$HOME/flop-backup-$(date -u +%Y%m%d).tgz" \
  account.json .env .validator-join.json .join-request.json \
  -C "$V" chains/flop_testnet/keystore node_key.dat \
  -C "$D" .
```

Move the archive off-server encrypted and delete the local copy. Never run two servers with the same validator keys (**double-signing risk**).

---

## 15. Rewards, Stake, Claiming Inference Fees, and On-Chain Identity

### Rewards and Stake

- **No delegation:** Per the Validator FAQ, there is no delegated staking to validators or miners; the `1,200,000 FLOP` bond per seat is strictly self-stake.
- **Validator share:** The active set splits `10%` of block rewards equally across seats, plus `15%` of inference fees. Holding a higher stake does **not** increase your share. The ratified rule locks half of the block reward share; as of this writing, the runtime pays it out fully liquid.
- **Where rewards land:** Block rewards are credited directly to the validator account in batches (a new validator may show `0` in `24h Rewards` on the explorer before the first payout). **Inference fee shares do not arrive automatically** — they must be claimed.
- **Do not touch the account unnecessarily:** Adding funds to or moving rewards out of a sponsored validator account is not documented as safe. Ask FLOP before submitting any transaction from this account other than claiming inference fees or setting an on-chain identity below.
- **Testnet value:** Test FLOP has no monetary value. Airdrop rules live at [flop.finance/airdrop](https://flop.finance/airdrop).

### Claiming Inference Fees and Setting On-Chain Identity

Both actions are transactions signed by the validator account itself. They do **not** touch the node, `.env`, or Docker volumes, and require no restart.

- **Inference fees (`validators.claim_inference_fees`):** The validator share of inference fees accumulates in a pool per active seat until the account submits `validators.claim_inference_fees(validator, None)`. Unclaimed fees do not expire, and claiming does not reduce future accumulation. `@flop-labs/cli` does not include this command (checked `0.10.8` – `0.12.3`), so the helper script below uses `@polkadot/api` bundled inside the official CLI image. Over 400 validator claim transactions were observed on Testnet through December 18, 2026.
- **On-chain identity (`identity.set_identity`):** Sets a display name on your account. Locks a refundable deposit of `2.017 FLOP` + `0.001 FLOP` per byte (returned via `identity.clear_identity`). As of December 19, 2026, the Hotspot explorer does not display this name.
- **Observed fees (December 19, 2026):** Claim ≈ `0.56 FLOP`, set identity ≈ `0.26 FLOP`.

> **Security note:** `flop-validator-tx.mjs` is a third-party helper script (by HazenNetworkSolutions), not an official FLOP Labs artifact, and it reads `account.json` (which contains your seed) read-only inside the container. Even after verifying its SHA-256, review the script source before running it with a live `account.json`. It checks the genesis hash and confirms that the seed-derived address matches `ss58Address` before signing; the seed stays in memory and is never written or transmitted.

```bash
cd "$HOME/flop/validator-public-testnet"
curl -fsSLO https://raw.githubusercontent.com/hazennetworksolutions/flop-testnet/main/flop-validator-tx.mjs
echo "59fba01980851529d7c3b4da8f0c0f6b0e6026920ab0a086c1a47f0c348234d1  flop-validator-tx.mjs" | sha256sum -c

IMG=ghcr.io/flop-labs/flop-core/cli@sha256:0fc95ddf448743c3c83230b80ecc1fc110984e1d32e3f57ed73a17d6e2bdc8e5
docker pull "$IMG"
```

**Claim inference fees** — always run `MODE=dry` first (signs locally, sends nothing; prints address, pending amount, and fee):

```bash
docker run --rm -i -e ACTION=claim -e MODE=dry \
  -v "$PWD/account.json:/work/account.json:ro" \
  --entrypoint node "$IMG" --input-type=module - < flop-validator-tx.mjs
```

If the address and amount look correct, send once with `MODE=send` (waits for finalization and prints the tx hash and events; if it errors, check the explorer before retrying):

```bash
docker run --rm -i -e ACTION=claim -e MODE=send \
  -v "$PWD/account.json:/work/account.json:ro" \
  --entrypoint node "$IMG" --input-type=module - < flop-validator-tx.mjs
```

**Set on-chain identity** — same workflow with `ACTION=identity` and your display name (run `MODE=dry` first, then `MODE=send`):

```bash
docker run --rm -i -e ACTION=identity -e NAME=YourDisplayName -e MODE=dry \
  -v "$PWD/account.json:/work/account.json:ro" \
  --entrypoint node "$IMG" --input-type=module - < flop-validator-tx.mjs
```

- **Read-only check (no `account.json` mounted):** add `-e MODE=read -e VAL=<YOUR_SS58>` and omit the `-v` line.
- **Verification:** After a claim, your free balance increases by the claimed amount minus the fee. After setting an identity, `identity.identityOf(<address>)` in polkadot.js Apps (*Developer → Chain state*) displays your name.

### Critical Rules (Do NOT)

- Do not self-fund or self-register the account (closes the sponsored path).
- Do not share or commit `account.json`, `.env`, `keystore/`, `node_key.dat`, `.validator-join.json`, or `.join-request.json`.
- Do not open a legacy `.4`/`.5` archive DB under `0.5.0-testnet.6`.
- Do not run `down -v` or restore an older signing DB on an active validator.
- Do not increase `--rpc-max-response-size` for `#2399`.

---

## 16. Reference Paths and Official Links

| Path / File | Contents |
| :--- | :--- |
| `~/flop/validator-public-testnet/` | Signing bundle, `account.json`, `.env`, `.join-status.json` |
| `<project>_validator-data` | RocksDB (`chains/flop_testnet/db/full`), `keystore/`, `node_key.dat` |
| `<project>_da-data` | DA state (~5.3 GB) |
| `~/flop-pruned/current-image.env` | Active `@sha256` image record used by `flop-validator.sh` |
| [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | Log glossary, `#2399`, canonical check, legacy archive migration, Devnet rehearsal |

**Official Links:**
- **Testnet & Airdrop:** [flop.finance/testnet](https://flop.finance/testnet) · [flop.finance/airdrop](https://flop.finance/airdrop)
- **Docs:** [docs.flop.network/operators](https://docs.flop.network/operators) · [docs.flop.network/testnet-validator-prep](https://docs.flop.network/testnet-validator-prep) · [docs.flop.network/docs/network-testnet](https://docs.flop.network/docs/network-testnet) · [docs.flop.network/docs/validator-faq](https://docs.flop.network/docs/validator-faq)
- **Explorer & Support:** [testnet.flopscan.io](https://testnet.flopscan.io) · [ask.flop.finance](https://ask.flop.finance) · X: `@flop_labs`
- **Releases:** [github.com/flop-labs/network/releases](https://github.com/flop-labs/network/releases) *(use **Watch → Custom → Releases** or `releases.atom` to get notified of updates)*

> **Disclaimer:** MIT License ([LICENSE](LICENSE)). Operating a FLOP node is technical infrastructure work, not financial advice. Test FLOP has no monetary value.