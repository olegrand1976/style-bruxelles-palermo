#!/usr/bin/env bash
# CI directe (sans GitHub Actions) : rejoue sur un commit exact le job « quality » (« Lint & build Nuxt ») de .github/workflows/ci.yml (aussi
# appelé par deploy-gcp.yml avant la production), sur la machine locale (Z620, dellstation, i3…). Décision d'Olivier du
# 30/11/2026 : GitHub Actions en dernier recours seulement, la chaîne locale appelle scripts/direct.
#
#   scripts/direct/ci.sh [<commit>] [--statut]
#
# <commit>   : défaut HEAD. Testé dans une copie propre (git worktree détaché dans un dossier temporaire) : ni .env, ni
#              fichiers non suivis, ni modifications locales.
# --statut   : publie le résultat sur le commit (statut GitHub « direct-ci », visible sur la PR ; les statuts de commit
#              ne passent pas par GitHub Actions). scripts/direct/deploy-prod-gcp.sh exige ce statut vert.
#
# Jobs rejoués (mêmes commandes, mêmes versions que le workflow ; À GARDER SYNCHRONES, contrôlé par
# scripts/direct/coherence_test.sh, premier job) :
#   quality : Node 20 (image node:20-bookworm), npm install, npm run build (le job ne lance ni lint ni jest).
# La production (job « deploy » de deploy-gcp.yml) n'est jamais lancée ici : scripts/direct/deploy-prod-gcp.sh, à la
# main.
#
# Prérequis : git, Docker (images officielles, téléchargées au besoin), accès au registre npm ; gh pour --statut.
# Journaux : ${DIRECT_LOG_DIR:-/tmp/ci-direct}/<commit court>/.
BRANCHE=main
GH_REPO_DEFAUT=olegrand1976/style-bruxelles-palermo
set -euo pipefail

COMMIT=HEAD
STATUT=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --statut) STATUT=1 ;;
    -h|--help) awk 'NR > 1 && /^#/ {sub(/^# ?/, ""); print; next} NR > 1 {exit}' "$0"; exit 0 ;;
    -*) echo "option inconnue : $1" >&2; exit 2 ;;
    *) COMMIT="$1" ;;
  esac
  shift
done

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
GH_REPO="${GH_REPO:-$GH_REPO_DEFAUT}"
heure() { TZ=Europe/Brussels date +%H:%M:%S; }
etape() { echo "== $(heure) $*"; }

for outil in git docker; do
  command -v "$outil" >/dev/null || { echo "outil manquant : $outil" >&2; exit 1; }
done
[ "$STATUT" = 0 ] || command -v gh >/dev/null || { echo "outil manquant : gh (--statut)" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "Docker injoignable (les outils de la CI tournent dans les images officielles)" >&2; exit 1; }

git fetch -q origin "$BRANCHE" 2>/dev/null || echo "AVERTISSEMENT : fetch de origin/${BRANCHE} impossible, référence locale utilisée"
SHA="$(git rev-parse --verify "${COMMIT}^{commit}")"
SHORT="${SHA::12}"
etape "commit ${SHORT} ($(git log -1 --format=%s "$SHA" | cut -c1-80))"

LOG_DIR="${DIRECT_LOG_DIR:-${TMPDIR:-/tmp}/ci-direct}/${SHORT}"
mkdir -p "$LOG_DIR"
MACHINE="$(hostname -s)"
statut() { # état description
  [ "$STATUT" = 1 ] || return 0
  gh api -X POST "repos/${GH_REPO}/statuses/${SHA}" -f state="$1" -f context=direct-ci \
    -f description="$(printf '%s' "$2 (${MACHINE})" | cut -c1-140)" >/dev/null || echo "statut GitHub non publié" >&2
}

# --- Copie propre du commit ----------------------------------------------------------------------------------------
TRAVAIL="$(mktemp -d "${TMPDIR:-/tmp}/ci-direct-${SHORT}-XXXXXX")"
SRC="$TRAVAIL/src"
LABEL="ci-direct-${SHORT}-$$"
# Caches des gestionnaires de paquets (npm, pip, Go), partagés entre les passages : seulement des téléchargements.
CACHE="${DIRECT_CACHE_DIR:-${HOME}/.cache/ci-direct}"
mkdir -p "$CACHE"
# Docker sans privilèges (rootless) : root du conteneur = l'utilisateur courant. Sinon, rendre les fichiers créés.
PROPRIO=""
docker info --format '{{join .SecurityOptions " "}}' 2>/dev/null | grep -q rootless || PROPRIO="$(id -u):$(id -g)"
nettoyer() {
  local ids
  ids="$(docker ps -aq --filter "label=ci-direct=${LABEL}" 2>/dev/null || true)"
  # shellcheck disable=SC2086  # liste d'identifiants
  [ -z "$ids" ] || docker rm -f $ids >/dev/null 2>&1 || true
  git -C "$ROOT" worktree remove --force "$SRC" >/dev/null 2>&1 || true
  rm -rf "$TRAVAIL"
}
trap nettoyer EXIT
trap 'exit 130' INT TERM HUP
git worktree add -q --detach "$SRC" "$SHA"

job() { # nom commande… (lancée dans la copie propre, journal à part)
  local nom="$1"; shift
  local t0; t0=$(date +%s)
  etape "${nom} (journal : ${LOG_DIR}/${nom}.log)"
  # Sous-shell en arrière-plan puis wait : dans un « if », set -e serait ignoré et une étape en échec passerait.
  (cd "$SRC" && "$@") >"${LOG_DIR}/${nom}.log" 2>&1 &
  if ! wait "$!"; then
    tail -40 "${LOG_DIR}/${nom}.log"
    echo "== ${nom} : ÉCHEC"
    statut failure "${nom} en échec"
    exit 1
  fi
  echo "== ${nom} : OK ($(( $(date +%s) - t0 )) s)"
}

# conteneur <image> [options docker…] -- <script> : lance le script (bash -euo pipefail) dans un conteneur jetable de
# l'image officielle de l'outil, la copie propre montée sur /src et le cache sur /cache.
conteneur() {
  local image="$1"; shift
  local opts=()
  while [ "$1" != "--" ]; do opts+=("$1"); shift; done
  shift
  local rendre=""
  [ -z "$PROPRIO" ] || rendre="trap 'chown -R ${PROPRIO} /src /cache' EXIT; "
  docker run --rm --label "ci-direct=${LABEL}" -v "$SRC:/src" -v "$CACHE:/cache" -w /src \
    -e npm_config_cache=/cache/npm -e PIP_CACHE_DIR=/cache/pip -e PIP_ROOT_USER_ACTION=ignore \
    -e GOMODCACHE=/cache/go/mod -e GOCACHE=/cache/go/build -e CI=true \
    "${opts[@]}" "$image" bash -euo pipefail -c "${rendre}$1"
}

# service <nom> <image> [options docker…] : démarre un service du job (comme « services: » du workflow). Le premier
# service porte l'espace réseau ; les suivants et le conteneur de tests le rejoignent (--network container:…), si
# bien que les adresses localhost:<port> du workflow restent valables.
service() {
  local nom="$1" image="$2"; shift 2
  docker run -d --name "${LABEL}-${nom}" --label "ci-direct=${LABEL}" "$@" "$image" >/dev/null
}
attendre() { # description commande… : 60 essais espacés de 2 s (health-cmd du service)
  local desc="$1"; shift
  for _ in $(seq 60); do "$@" >/dev/null 2>&1 && return 0; sleep 2; done
  echo "service ${desc} pas prêt après 120 s" >&2
  return 1
}

IMAGE_NODE=node:20-bookworm
job_quality() {
  conteneur "$IMAGE_NODE" -- '
    node --version
    npm install
    npm run build'
}

statut pending "tests en cours"
debut=$(date +%s)
if [ -f "$SRC/scripts/direct/coherence_test.sh" ]; then
  job coherence bash scripts/direct/coherence_test.sh
fi
job quality job_quality
duree=$(( ($(date +%s) - debut) / 60 ))
etape "build vert sur ${SHORT} (${duree} min)"
statut success "quality (build Nuxt) vert en ${duree} min"
