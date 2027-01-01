#!/usr/bin/env bash
set -euo pipefail

# Tunes Linux kernel networking parameters and CPU governor for high-concurrency
# WebSocket / TCP relay workloads on BVDKKH Workspace hosts (e.g., 10.0.2.209).
# Idempotent; must be executed as root (sudo).

if [[ "${EUID}" -ne 0 ]]; then
  echo "ERROR: Run this script with sudo: sudo bash $0" >&2
  exit 1
fi

SYSCTL_FILE="/etc/sysctl.d/99-bvdkkh-socket.conf"
echo "==> Writing ${SYSCTL_FILE}..."
cat > "${SYSCTL_FILE}" <<'EOF'
# BVDKKH Workspace — high-concurrency WebSocket / TCP relay tuning
fs.file-max = 262144
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 4096
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_keepalive_time = 60
net.ipv4.tcp_keepalive_intvl = 15
net.ipv4.tcp_keepalive_probes = 4
EOF

echo "==> Applying sysctl settings..."
sysctl --system >/dev/null

echo "==> Setting CPU scaling governor to 'performance'..."
GOVERNOR_FILES=()
for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
  if [[ -w "${gov}" ]]; then
    echo "performance" > "${gov}"
    GOVERNOR_FILES+=("${gov}")
  fi
done

if [[ "${#GOVERNOR_FILES[@]}" -gt 0 ]]; then
  SERVICE_FILE="/etc/systemd/system/bvdkkh-cpu-performance.service"
  cat > "${SERVICE_FILE}" <<'EOF'
[Unit]
Description=Set CPU scaling governor to performance for BVDKKH Workspace
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/bash -c 'for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do [ -w "$g" ] && echo performance > "$g"; done; true'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable bvdkkh-cpu-performance.service >/dev/null
  echo "==> Enabled persistent unit: ${SERVICE_FILE}"
else
  echo "WARN: No writable cpufreq scaling_governor found (VM or fixed clock)."
fi

echo "==> Verification summary:"
sysctl \
  fs.file-max \
  net.core.somaxconn \
  net.ipv4.tcp_max_syn_backlog \
  net.ipv4.ip_local_port_range \
  net.ipv4.tcp_keepalive_time \
  net.ipv4.tcp_keepalive_intvl \
  net.ipv4.tcp_keepalive_probes

echo -n "CPU governors: "
cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor 2>/dev/null | sort -u | tr '\n' ' ' || echo "N/A"
echo
echo "==> Done."
