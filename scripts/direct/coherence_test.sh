#!/usr/bin/env bash
# Cohérence des replis directs avec les workflows GitHub (décision d'Olivier du 30/11/2026) : échoue dès qu'un workflow
# change un élément que scripts/direct/ci.sh ou scripts/direct/deploy-prod-gcp.sh rejoue (commande, version d'outil,
# image de service, variable, projet ou région GCP) ou ajoute un job. Contrôle textuel, sans réseau ni Docker. Lancé
# par scripts/direct/ci.sh (job « coherence »).
#
#   bash scripts/direct/coherence_test.sh
# shellcheck disable=SC2016  # motifs cherchés tels quels (${…} littéraux des workflows et des scripts)
set -euo pipefail
cd "$(dirname "$0")/../.."
ECHECS=0
ko() { echo "INCOHÉRENT : $*"; ECHECS=1; }
contient() { # fichier texte description
  grep -qF -- "$2" "$1" || ko "$3 : « $2 » absent de $1"
}
jobs_de() { # fichier → noms des jobs
  awk '/^jobs:/{j=1; next} j && /^  [A-Za-z0-9_-]+:$/ {sub(/^  /,""); sub(/:$/,""); print}' "$1"
}
env_de() { # fichier indentation → CLÉ=valeur de chaque bloc « env: » à cette indentation (guillemets retirés)
  awk -v n="$2" '
    function ind(s) { match(s, /^ */); return RLENGTH }
    { ligne = $0; sub(/^ */, "", ligne) }
    !p && ligne == "env:" && ind($0) == n { p = 1; next }
    p {
      if (ligne == "" || ligne ~ /^#/) next
      if (ind($0) <= n) { p = 0; next }
      k = ligne; sub(/:.*/, "", k); v = ligne; sub(/^[^:]*: */, "", v)
      gsub(/^["\047]|["\047]$/, "", v); print k "=" v
    }' "$1"
}
jobs_connus() { # fichier rejoués… -- sans_objet… : chaque job rejoué doit exister, tout job doit être connu
  local f="$1"; shift
  local rejoues=() connus=() j
  while [ "$1" != "--" ]; do rejoues+=("$1"); shift; done
  shift
  connus=("${rejoues[@]}" "$@")
  local jobs; jobs="$(jobs_de "$f")"
  for j in "${rejoues[@]}"; do
    grep -qx -- "$j" <<<"$jobs" || ko "job ${j} absent de ${f} (rejoué par scripts/direct)"
  done
  for j in $jobs; do
    printf '%s\n' "${connus[@]}" | grep -qx -- "$j" || ko "job ${j} de ${f} inconnu du repli (à rejouer dans scripts/direct, ou à déclarer sans objet ici)"
  done
}
env_reprise() { # workflow indentation script [clés exclues…] : chaque CLÉ=valeur du workflow figure dans le script
  local wf="$1" n="$2" sh="$3"; shift 3
  local kv
  while IFS= read -r kv; do
    [ -n "$kv" ] || continue
    case " $* " in *" ${kv%%=*} "*) continue ;; esac
    contient "$sh" "$kv" "variable de ${wf}"
  done < <(env_de "$wf" "$n")
}
CI_YML=.github/workflows/ci.yml
DEP_YML=.github/workflows/deploy-gcp.yml
CI_SH=scripts/direct/ci.sh
DEP_SH=scripts/direct/deploy-prod-gcp.sh

# --- CI → ci.sh (job quality) ---------------------------------------------------------------------------------------
jobs_connus "$CI_YML" quality --
contient "$CI_YML" 'node-version: "20"' "version de Node"
contient "$CI_SH" 'IMAGE_NODE=node:20-' "version de Node"
for cmd in 'npm install' 'npm run build'; do
  contient "$CI_YML" "run: $cmd" "commande du workflow"
  contient "$CI_SH" "$cmd" "commande rejouée"
done
nb_run="$(grep -c '^ *run: ' "$CI_YML" || true)"
[ "$nb_run" = 2 ] || ko "${CI_YML} : ${nb_run} étapes run: (2 connues : install, build) — à reporter dans ${CI_SH}"

# --- Deploy GCP production → deploy-prod-gcp.sh (manuel, jamais lancé par la chaîne) --------------------------------
jobs_connus "$DEP_YML" deploy -- quality   # quality : uses ci.yml (rejoué par ci.sh, statut direct-ci exigé)
contient "$DEP_YML" 'uses: ./.github/workflows/ci.yml' "tests avant déploiement"
env_reprise "$DEP_YML" 0 "$DEP_SH" GCP_WORKLOAD_IDENTITY_PROVIDER GCP_SERVICE_ACCOUNT   # fédération GitHub : sans objet
for motif in \
  'gcloud builds submit' \
  '--config=infra/gcp/cloudbuild.yaml' \
  'gcloud run services describe style-bruxelles-palermo-web'; do
  contient "$DEP_YML" "$motif" "étape de déploiement"
  contient "$DEP_SH" "$motif" "étape rejouée"
done
nb_etapes="$(awk '/^  deploy:/{p=1} p && /^      - name:/ {n++} END {print n+0}' "$DEP_YML")"
[ "$nb_etapes" = 5 ] || ko "${DEP_YML} : ${nb_etapes} étapes dans deploy (5 connues) — à reporter dans ${DEP_SH}"

if [ "$ECHECS" = 0 ]; then echo "replis directs cohérents avec les workflows"; else exit 1; fi
