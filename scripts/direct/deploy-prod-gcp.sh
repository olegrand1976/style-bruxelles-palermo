#!/usr/bin/env bash
# Déploiement PRODUCTION GCP manuel (sans GitHub Actions) : rejoue le job « deploy » de .github/workflows/deploy-gcp.yml
# (Cloud Build infra/gcp/cloudbuild.yaml : image web puis service Cloud Run style-bruxelles-palermo-web), projet
# premedica-prod-2025. JAMAIS lancé par la chaîne locale : à la main, par Olivier (décision du 30/11/2026 : la
# production n'est jamais automatique).
#
#   scripts/direct/deploy-prod-gcp.sh --commit <sha> [--dry-run]                     # défaut : affiche les commandes
#   scripts/direct/deploy-prod-gcp.sh --commit <sha> --appliquer --confirmer-prod    # déploie réellement
#
# Garde-fous : refuse sans --confirmer-prod ; le commit doit être dans origin/main (seule branche que le workflow
# déploie) et porter le statut direct-ci vert (scripts/direct/ci.sh <sha> --statut) ; travaille sur une copie propre du
# commit. Identifiants : ceux de gcloud déjà posés sur la machine par l'opérateur (gcloud auth login), avec les droits
# du compte github-sbp-deploy ; aucune clé dans le dépôt ni dans les journaux.
BRANCHE=main
GH_REPO_DEFAUT=olegrand1976/style-bruxelles-palermo
OPTION_CONFIRMATION=--confirmer-prod
CIBLE_HUMAINE="PRODUCTION GCP style-bruxelles-palermo"
# Variables du workflow (env:), sauf la fédération d'identité GitHub (sans objet ici).
export GCP_PROJECT_ID=premedica-prod-2025
export GCP_RUN_REGION=europe-west9
export SBP_PUBLIC_SITE_URL=https://style-bruxelles-palermo.be
set -euo pipefail

COMMIT=""
APPLIQUER=0
CONFIRME=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --commit) COMMIT="${2:?--commit <sha>}"; shift ;;
    --dry-run) APPLIQUER=0; FORCER_DRY=1 ;;
    --appliquer) APPLIQUER=1; [ "$OPTION_CONFIRMATION" != --appliquer ] || CONFIRME=1 ;;
    "$OPTION_CONFIRMATION") CONFIRME=1 ;;
    -h|--help) awk 'NR > 1 && /^#/ {sub(/^# ?/, ""); print; next} NR > 1 {exit}' "$0"; exit 0 ;;
    *) echo "option inconnue : $1" >&2; exit 2 ;;
  esac
  shift
done
[ -z "${FORCER_DRY:-}" ] || APPLIQUER=0
[ -n "$COMMIT" ] || { echo "--commit <sha> obligatoire (le commit exact à déployer)" >&2; exit 2; }
if [ "$APPLIQUER" = 1 ] && [ "$CONFIRME" = 0 ]; then
  echo "REFUS : --appliquer exige ${OPTION_CONFIRMATION} (${CIBLE_HUMAINE})." >&2
  exit 2
fi

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
GH_REPO="${GH_REPO:-$GH_REPO_DEFAUT}"
heure() { TZ=Europe/Brussels date +%H:%M:%S; }
etape() { echo "== $(heure) $*"; }
# lancer commande… : affichée en --dry-run (défaut), exécutée avec --appliquer.
lancer() {
  if [ "$APPLIQUER" = 1 ]; then
    echo "+ $*"
    "$@"
  else
    printf '[dry-run] (cd <copie du commit> &&'; printf ' %q' "$@"; echo ')'
  fi
}

git fetch -q origin "$BRANCHE" || { echo "fetch de origin/${BRANCHE} impossible" >&2; [ "$APPLIQUER" = 0 ] || exit 1; }
SHA="$(git rev-parse --verify "${COMMIT}^{commit}")"
SHORT="${SHA::12}"
etape "${CIBLE_HUMAINE} : commit ${SHORT} ($(git log -1 --format=%s "$SHA" | cut -c1-80)), mode $([ "$APPLIQUER" = 1 ] && echo APPLIQUER || echo dry-run)"

# Le workflow ne déploie que la branche qui le déclenche.
if ! git merge-base --is-ancestor "$SHA" "origin/${BRANCHE}"; then
  echo "REFUS : ${SHORT} n'est pas dans origin/${BRANCHE} (le workflow ne déploie que ${BRANCHE})." >&2
  [ "$APPLIQUER" = 0 ] || exit 1
fi

# Tests verts exigés : statut direct-ci (scripts/direct/ci.sh <sha> --statut).
etat="$(gh api "repos/${GH_REPO}/commits/${SHA}/statuses" --jq '[.[] | select(.context=="direct-ci")][0].state // "absent"' 2>/dev/null || echo "illisible")"
if [ "$etat" != success ]; then
  echo "REFUS : statut direct-ci de ${SHORT} = ${etat} (lancer d'abord scripts/direct/ci.sh ${SHORT} --statut)." >&2
  [ "$APPLIQUER" = 0 ] || exit 1
else
  echo "statut direct-ci : success"
fi

if [ "$APPLIQUER" = 1 ]; then
  # Identifiants gcloud déjà posés sur la machine par l'opérateur (aucune clé dans le dépôt ni dans les journaux).
  command -v gcloud >/dev/null || { echo "gcloud absent de cette machine" >&2; exit 1; }
  compte="$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null | head -1)"
  [ -n "$compte" ] || { echo "aucun compte gcloud actif (gcloud auth login)" >&2; exit 1; }
  echo "compte gcloud actif : ${compte}"
fi

# Copie propre du commit exact : rien d'autre que le commit n'est envoyé à Cloud Build.
TRAVAIL="$(mktemp -d "${TMPDIR:-/tmp}/deploy-direct-${SHORT}-XXXXXX")"
SRC="$TRAVAIL/src"
nettoyer() {
  git -C "$ROOT" worktree remove --force "$SRC" >/dev/null 2>&1 || true
  rm -rf "$TRAVAIL"
}
trap nettoyer EXIT
trap 'exit 130' INT TERM HUP
git worktree add -q --detach "$SRC" "$SHA"
cd "$SRC"
# Équivalent de google-github-actions/setup-gcloud (project_id) : projet par défaut des commandes gcloud.
export CLOUDSDK_CORE_PROJECT="$GCP_PROJECT_ID"

etape "Deploy web (Cloud Build)"
lancer gcloud builds submit \
  --config=infra/gcp/cloudbuild.yaml \
  --project="${GCP_PROJECT_ID}"

etape "Résumé"
if [ "$APPLIQUER" = 1 ]; then
  WEB_URL="$(gcloud run services describe style-bruxelles-palermo-web \
    --region="${GCP_RUN_REGION}" --project="${GCP_PROJECT_ID}" \
    --format='value(status.url)' 2>/dev/null || true)"
  echo "Site (custom) : ${SBP_PUBLIC_SITE_URL}"
  echo "Cloud Run     : ${WEB_URL}"
else
  echo "[dry-run] gcloud run services describe style-bruxelles-palermo-web --region=${GCP_RUN_REGION} --project=${GCP_PROJECT_ID} --format='value(status.url)'"
fi
