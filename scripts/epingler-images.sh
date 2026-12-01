#!/bin/sh
# Remplace les marqueurs DIGEST_* des fichiers du dépôt par l'empreinte réelle de chaque image.
# Compatible macOS (bash 3.2 / sh). À lancer depuis la racine du dépôt, Docker démarré.
set -eu

for paire in \
  "DIGEST_GITLEAKS ghcr.io/gitleaks/gitleaks:v8.30.1" \
  "DIGEST_SEMGREP semgrep/semgrep:1.185.0" \
  "DIGEST_TRIVY aquasec/trivy:0.76.2" \
  "DIGEST_CHECKOV bridgecrew/checkov:3.4.5" \
  "DIGEST_PYTHON python:3.12-slim"
do
  marqueur=${paire%% *}
  image=${paire#* }
  fichiers=$(grep -rl "$marqueur" --exclude-dir=.git --exclude=epingler-images.sh . || true)
  [ -z "$fichiers" ] && continue
  # Empreinte de l'index multi-architecture servi par le registre (identique pour tous les runners).
  digest=$(docker buildx imagetools inspect "$image" --format '{{json .Manifest.Digest}}' | tr -d '"')
  case "$digest" in sha256:*) ;; *) echo "Empreinte introuvable pour $image" >&2; exit 1 ;; esac
  echo "$image@$digest"
  for f in $fichiers; do
    perl -pi -e "s/\Q$marqueur\E/$digest/g" "$f"
  done
done

if grep -rn 'DIGEST_' --exclude-dir=.git --exclude=epingler-images.sh .; then
  echo "Marqueurs restants !" >&2; exit 1
fi
echo "OK : toutes les images sont épinglées par empreinte."
