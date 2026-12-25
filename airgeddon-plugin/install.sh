#!/usr/bin/env bash
# Install the WPSplinter airgeddon plugin + tooling paths.
# Run from the wpsplinter-ng repo root:
#   ./airgeddon-plugin/install.sh [airgeddon-plugins-dir]
#
# Optional environment overrides:
#   WPWPSPLINTER_TOOL     path to WPSplinter.py (default shown in plugin)
#   WPWPSPLINTER_PROFILE  default profile JSON
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname -- "${SCRIPT_DIR}")"
AG_PLUGINS="${1:-}"

if [ -z "${AG_PLUGINS}" ]; then
	for cand in /usr/share/airgeddon/plugins /usr/local/share/airgeddon/plugins; do
		if [ -d "${cand}" ]; then AG_PLUGINS="${cand}"; break; fi
	done
fi
if [ -z "${AG_PLUGINS}" ]; then
	echo "[-] airgeddon plugins dir not found; pass it: $0 <plugins-dir>" >&2
	exit 1
fi

install -m 0644 "${SCRIPT_DIR}/wpsplinter.sh" "${AG_PLUGINS}/wpsplinter.sh"
echo "[+] installed ${AG_PLUGINS}/wpsplinter.sh"
echo "[i] default profile: ${REPO_DIR}/profiles/DGN2200v4-V1.0.0.126_1.0.126.chk.json"
echo "[i] override WPWPSPLINTER_TOOL / WPWPSPLINTER_PROFILE to retarget"
echo "[i] python deps: pip install -r ${REPO_DIR}/requirements.txt"
