#!/usr/bin/env bash
# Scénario V3 : montée en charge (R3)
# Lance ab -n 2000 -c 50 sur la plateforme et relève le débit (requêtes par seconde).
# À lancer deux fois, avec NB_APP=2 puis NB_APP=4 (voir 4.1 du dossier), puis à comparer.
# Usage : scenarios/v3.sh
#   CHEMIN=/resultat?matricule=... scenarios/v3.sh   pour solliciter aussi la base
#   ADRESSE=http://192.168.58.10 scenarios/v3.sh     pour passer par E1
set -euo pipefail
cd "$(dirname "$0")/.."

ADRESSE="${ADRESSE:-http://localhost:8080}"
CHEMIN="${CHEMIN:-/info}"
REQUETES=2000
CONCURRENCE=50
NB_APP=$(cat .vagrant/nb_app 2>/dev/null || echo 2)
EXTENSIONS_ACTIVES=$(cat .vagrant/extensions 2>/dev/null || true)
FICHIER_MESURE="mesures/v3-n${NB_APP}-$(date +%F-%H%M%S).txt"
# Sous Windows, ab essaie ::1 en premier avec « localhost » : on force IPv4.
ADRESSE_AB="${ADRESSE/localhost/127.0.0.1}"

command -v ab >/dev/null || { echo "ab (ApacheBench) est introuvable dans le PATH." >&2; exit 1; }

# On ne mesure pas une plateforme qui ne répond pas.
CODE_SANTE=$(curl -s -o /dev/null -w '%{http_code}' -m 5 "$ADRESSE/sante" || true)
if [ "$CODE_SANTE" != "200" ]; then
  echo "La plateforme ne répond pas correctement (/sante : $CODE_SANTE). Mesure annulée." >&2
  exit 1
fi

# On attend que les NB_APP serveurs soient tous en service : la sonde du répartiteur
# met quelques secondes à les accepter, et la mesure serait faussée sinon.
SERVEURS_VUS=0
for essai in $(seq 1 30); do
  SERVEURS_VUS=$(for i in $(seq 1 $((NB_APP * 3))); do
    curl -s -f -m 2 "$ADRESSE/info" || true
    echo
  done | grep -v '^$' | sort -u | wc -l)
  [ "$SERVEURS_VUS" -ge "$NB_APP" ] && break
  sleep 2
done
if [ "$SERVEURS_VUS" -lt "$NB_APP" ]; then
  echo "Seulement $SERVEURS_VUS serveur(s) sur $NB_APP répondent. Mesure annulée." >&2
  exit 1
fi

mkdir -p mesures
{
  echo "date : $(date)"
  echo "commit : $(git rev-parse --short HEAD)"
  echo "NB_APP : $NB_APP"
  echo "serveurs en service avant la mesure : $SERVEURS_VUS"
  echo "extensions : ${EXTENSIONS_ACTIVES:-aucune}"
  echo "commande : ab -n $REQUETES -c $CONCURRENCE $ADRESSE_AB$CHEMIN"
  echo
} > "$FICHIER_MESURE"

# Sortie d'ab enregistrée sans retouche (seuls les retours chariot Windows sont retirés).
set +e
ab -n "$REQUETES" -c "$CONCURRENCE" "$ADRESSE_AB$CHEMIN" 2>&1 | tr -d '\r' | tee -a "$FICHIER_MESURE"
CODE_AB=${PIPESTATUS[0]}
set -e

{
  echo
  echo "=== Résumé ==="
  echo "code de sortie ab : $CODE_AB"
  grep -E "^(Requests per second|Failed requests|Non-2xx responses)" "$FICHIER_MESURE" || true
} | tee -a "$FICHIER_MESURE"

[ "$CODE_AB" -eq 0 ] || exit 1