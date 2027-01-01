#!/usr/bin/env bash
set -euo pipefail

# Non-destructive helper to copy PostgreSQL and Valkey Docker volumes from HDD
# (/mnt/data/docker) onto SSD (/var/lib/bvdkkh-ssd/{postgres,valkey}).
# Keeps the original HDD Docker volumes intact as an instant rollback.
# Must be executed as root (sudo) on the host (e.g., 10.0.2.209).

if [[ "${EUID}" -ne 0 ]]; then
  echo "ERROR: Run this script with sudo: sudo bash $0" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DEPLOY_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
SSD_BASE="/var/lib/bvdkkh-ssd"
MIN_FREE_GB=20

AVAIL_GB="$(df -BG --output=avail / | tail -n 1 | tr -dc '0-9')"
if [[ -z "${AVAIL_GB}" || "${AVAIL_GB}" -lt "${MIN_FREE_GB}" ]]; then
  echo "ERROR: Root SSD '/' has only ${AVAIL_GB:-unknown} GB free (need >= ${MIN_FREE_GB} GB)." >&2
  echo "If SSD LVM has unallocated space, inspect with 'vgs' and expand safely first:" >&2
  echo "  sudo lvextend -L +200G -r /dev/ubuntu-vg/ubuntu-lv" >&2
  exit 1
fi

if [[ -e "${SSD_BASE}/postgres" || -e "${SSD_BASE}/valkey" ]]; then
  echo "ERROR: Target directory ${SSD_BASE}/postgres or ${SSD_BASE}/valkey already exists." >&2
  echo "Refusing to overwrite existing SSD data. Inspect and move it aside manually if intended." >&2
  exit 1
fi

PG_VOLUME="$(docker inspect bvdkkh-workspace-postgres --format '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Name}}{{end}}{{end}}' 2>/dev/null || true)"
VK_VOLUME="$(docker inspect bvdkkh-workspace-valkey --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' 2>/dev/null || true)"

PG_VOLUME="${PG_VOLUME:-bvdkkh-workspace_postgres_data}"
VK_VOLUME="${VK_VOLUME:-bvdkkh-workspace_valkey_data}"

PG_SRC="$(docker volume inspect "${PG_VOLUME}" --format '{{.Mountpoint}}' 2>/dev/null || true)"
VK_SRC="$(docker volume inspect "${VK_VOLUME}" --format '{{.Mountpoint}}' 2>/dev/null || true)"

if [[ -z "${PG_SRC}" || ! -d "${PG_SRC}" ]]; then
  echo "ERROR: Could not resolve PostgreSQL volume mountpoint for '${PG_VOLUME}'." >&2
  exit 1
fi
if [[ -z "${VK_SRC}" || ! -d "${VK_SRC}" ]]; then
  echo "ERROR: Could not resolve Valkey volume mountpoint for '${VK_VOLUME}'." >&2
  exit 1
fi

STAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="/mnt/data/backups/pre-ssd-migration-${STAMP}"
mkdir -p "${BACKUP_DIR}"

echo "==> Creating safety pg_dump backup at ${BACKUP_DIR}/postgres.dump..."
PG_USER="bvdkkh"
PG_DB="bvdkkh_workspace"
if [[ -f "${DEPLOY_DIR}/.env" ]]; then
  ENV_USER="$(grep -E '^POSTGRES_USER=' "${DEPLOY_DIR}/.env" | cut -d= -f2- | tr -d '\r' || true)"
  ENV_DB="$(grep -E '^POSTGRES_DB=' "${DEPLOY_DIR}/.env" | cut -d= -f2- | tr -d '\r' || true)"
  [[ -n "${ENV_USER}" ]] && PG_USER="${ENV_USER}"
  [[ -n "${ENV_DB}" ]] && PG_DB="${ENV_DB}"
fi
docker exec bvdkkh-workspace-postgres pg_dump -U "${PG_USER}" -d "${PG_DB}" -Fc > "${BACKUP_DIR}/postgres.dump"
if [[ ! -s "${BACKUP_DIR}/postgres.dump" ]]; then
  echo "ERROR: Safety backup postgres.dump is empty. Aborting." >&2
  exit 1
fi
sha256sum "${BACKUP_DIR}/postgres.dump" > "${BACKUP_DIR}/SHA256SUMS"

echo "==> Stopping server, postgres, and valkey for a clean snapshot copy..."
docker stop bvdkkh-workspace-server bvdkkh-workspace-postgres bvdkkh-workspace-valkey

echo "==> Copying data to SSD (${SSD_BASE}) preserving ownership and permissions..."
mkdir -p "${SSD_BASE}"
cp -a "${PG_SRC}" "${SSD_BASE}/postgres"
cp -a "${VK_SRC}" "${SSD_BASE}/valkey"

echo "==> Copy complete! Original HDD volumes were NOT deleted (safe rollback):"
echo "    - ${PG_VOLUME} (${PG_SRC})"
echo "    - ${VK_VOLUME} (${VK_SRC})"
echo
echo "==> Next step: add the following block to ${DEPLOY_DIR}/docker-compose.override.yml:"
cat <<'EOF'

volumes:
  postgres_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /var/lib/bvdkkh-ssd/postgres
  valkey_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /var/lib/bvdkkh-ssd/valkey
EOF
echo
echo "==> Then recreate the stack with the 8 GiB override profile:"
echo "    cd ${DEPLOY_DIR}"
echo "    docker compose -f docker-compose.yml -f docker-compose.8gb-host.yml -f docker-compose.override.yml up -d"
echo
echo "==> Verify:"
echo "    docker inspect bvdkkh-workspace-postgres bvdkkh-workspace-valkey --format '{{.Name}}: {{range .Mounts}}{{.Source}} -> {{.Destination}}{{end}}'"
echo "    docker ps --format 'table {{.Names}}\t{{.Status}}'"
