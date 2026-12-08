#!/usr/bin/env bash
# Installe Localive sur un Mac Apple Silicon (M1 et suivants) : Python, llama.cpp (Metal), les
# modèles, et en option un service launchd qui démarre Localive à l'ouverture de session.
#
#   scripts/install-macos.sh                    # transcription sur le GPU Apple (mps)
#   scripts/install-macos.sh --device cpu       # transcription sur le processeur
#   scripts/install-macos.sh --launchd          # + démarrage automatique (launchd)
#   scripts/install-macos.sh --skip-voice       # Phonon plus tard (accès Hugging Face)
#   scripts/install-macos.sh --no-tool-router   # omet le téléchargement du routeur (5,16 Go)
#   scripts/install-macos.sh --models gemma-e4b # autres modèles de raisonnement (ou all)
#
# Prérequis : uv (brew install uv, ou https://docs.astral.sh/uv/). Docker Desktop seulement
# pour la recherche web (SearXNG). Relancer le script est sans risque : ce qui est déjà vérifié
# est conservé.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd)"
export UV_CACHE_DIR="$root/.runtime/uv-cache"

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
  echo "Ce script est prévu pour un Mac Apple Silicon (M1 et suivants)." >&2
  exit 1
fi

device="mps"; skip_voice=""; models=""; launchd=""; router=""
while [ $# -gt 0 ]; do
  case "$1" in
    --device) device="$2"; shift 2 ;;
    --skip-voice) skip_voice="--skip-voice"; shift ;;
    --tool-router|--no-tool-router) router="$1"; shift ;;
    --models) models="--models=$2"; shift 2 ;;
    --launchd) launchd="yes"; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "Option inconnue : $1" >&2; exit 2 ;;
  esac
done

echo "1/3 Environnement Python"
command -v uv >/dev/null || { echo "uv est requis : brew install uv" >&2; exit 1; }
python=".venv/bin/python"
[ -x "$python" ] || uv venv --python 3.12 .venv
# PyTorch pour macOS arm64 (PyPI) inclut déjà MPS, le GPU des puces Apple. Parakeet y passe par
# kestrel-mps-torch-ext, compilé pour chaque version mineure de PyTorch : rester dans celles
# qu'il connaît (2.9 à 2.14 aujourd'hui), sinon la transcription retombe sur le processeur.
torch_mps="torch>=2.9,<2.15"
uv pip install --python "$python" -e . "$torch_mps"
if [ "$device" = "mps" ]; then
  if ! "$python" -c "import torch, sys; sys.exit(0 if torch.backends.mps.is_available() else 1)"; then
    echo "  PyTorch ne voit pas le GPU Apple (MPS) : transcription sur le processeur."
    device="cpu"
  fi
fi

echo "2/3 Moteurs et modèles"
"$python" -m localive.install --device "$device" --llama metal $skip_voice $models $router

echo "3/3 Lancement"
chmod +x scripts/start.sh
if [ -n "$launchd" ]; then
  label="fr.lesfreresp.localive"
  plist="$HOME/Library/LaunchAgents/$label.plist"
  mkdir -p "$(dirname "$plist")" "$root/.runtime/logs"
  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>WorkingDirectory</key><string>$root</string>
  <key>ProgramArguments</key>
  <array><string>$root/scripts/start.sh</string></array>
  <key>RunAtLoad</key><true/>
  <!-- Relancé après un arrêt anormal ; un arrêt demandé (code 0) le laisse arrêté. -->
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>StandardOutPath</key><string>$root/.runtime/logs/launchd.log</string>
  <key>StandardErrorPath</key><string>$root/.runtime/logs/launchd.log</string>
</dict>
</plist>
PLIST
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist"
  echo "Service installé : launchctl print gui/$(id -u)/$label"
  echo "Arrêter : launchctl bootout gui/$(id -u)/$label"
else
  echo "Démarrer : scripts/start.sh"
fi
echo "Administration : http://127.0.0.1:8787"
