#!/usr/bin/env bash
# Rôle         : supervision (obs), extension E2
# Responsable  : ingénieur essais et observabilité
# Reçoit       : GRAFANA_ADMIN_PASSWORD ; les cibles dans /vagrant/config/noeuds.yml :
#                node_exporter sur le port 9100 de chaque VM,
#                métriques HAProxy sur le port 8405 des répartiteurs (/metrics)
# Produit      : Prometheus qui collecte ces cibles, Grafana sur le port 3000 d'obs,
#                avec un tableau de bord : débit du répartiteur et état de chaque serveur applicatif
# Vérification : pendant une charge, le débit monte sur le tableau de bord ;
#                après vagrant halt app1, app1 passe à l'état DOWN ; rejouer ne change rien
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

NOEUDS=${NOEUDS:-/vagrant/config/noeuds.yml}
R=${RACINE:-}   # préfixe vide en production ; sert uniquement aux essais hors machine
: "${GRAFANA_ADMIN_PASSWORD:?GRAFANA_ADMIN_PASSWORD absent : ajouter la variable au fichier .env}"

# ecrire FICHIER MODE : lit l'entrée standard, n'écrit le fichier que si le contenu
# change. Renvoie 0 si le fichier a été modifié, 1 sinon (rejouer ne change rien).
ecrire() {
  local fichier=$1 mode=$2 tmp
  tmp=$(mktemp)
  cat > "$tmp"
  mkdir -p "$(dirname "$fichier")"
  if [ -f "$fichier" ] && cmp -s "$tmp" "$fichier"; then rm -f "$tmp"; return 1; fi
  install -m "$mode" "$tmp" "$fichier"
  rm -f "$tmp"
  return 0
}

# --- 1. Mot de passe de Grafana : posé AVANT l'installation, il est lu au premier démarrage ---
MODIF_GRAFANA=0
if ecrire "$R/etc/systemd/system/grafana-server.service.d/mot-de-passe.conf" 600 <<EOF
[Service]
Environment="GF_SECURITY_ADMIN_PASSWORD=${GRAFANA_ADMIN_PASSWORD}"
EOF
then MODIF_GRAFANA=1; fi

# --- 2. Dépôt Grafana, puis Prometheus et Grafana en un seul apt-get ---
if ! command -v gpg >/dev/null 2>&1; then
  apt-get update -qq
  apt-get install -y -qq gnupg
fi
BESOIN_UPDATE=0
if [ ! -f "$R/etc/apt/keyrings/grafana.gpg" ]; then
  mkdir -p "$R/etc/apt/keyrings"
  curl -fsSL https://apt.grafana.com/gpg.key | gpg --dearmor -o "$R/etc/apt/keyrings/grafana.gpg"
  BESOIN_UPDATE=1
fi
if ecrire "$R/etc/apt/sources.list.d/grafana.list" 644 <<'EOF'
deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main
EOF
then BESOIN_UPDATE=1; fi

# Grafana vient de son propre dépôt : sa version est fixée pour que chaque reconstruction installe la même.
VERSION_GRAFANA=13.3.1
manquants=""
for p in prometheus grafana; do
  dpkg -s "$p" >/dev/null 2>&1 || manquants="$manquants $p"
done
manquants=${manquants/grafana/grafana=$VERSION_GRAFANA}
if [ -n "$manquants" ]; then
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends $manquants   # sans guillemets : une liste de paquets
elif [ "$BESOIN_UPDATE" -eq 1 ]; then
  apt-get update -qq
fi

# --- 3. Prometheus : cibles engendrées depuis noeuds.yml (aucune adresse en dur) ---
# tr -d '\r' : le fichier peut avoir des fins de ligne Windows
CONFIG_PROMETHEUS=$(tr -d '\r' < "$NOEUDS" | awk '
  /^- nom:/  { n++; nom[n] = $3 }
  /^  ip:/   { ip[n] = $2 }
  /^  role:/ { role[n] = $2 }
  END {
    print "global:"
    print "  scrape_interval: 5s"
    print "scrape_configs:"
    print "  - job_name: node"
    print "    static_configs:"
    for (i = 1; i <= n; i++)
      printf "      - targets: [\"%s:9100\"]\n        labels: {nom: \"%s\", role: \"%s\"}\n", ip[i], nom[i], role[i]
    print "  - job_name: haproxy"
    print "    metrics_path: /metrics"
    print "    static_configs:"
    for (i = 1; i <= n; i++)
      if (role[i] == "lb")
        printf "      - targets: [\"%s:8405\"]\n        labels: {nom: \"%s\"}\n", ip[i], nom[i]
  }')

if command -v promtool >/dev/null 2>&1; then
  printf '%s\n' "$CONFIG_PROMETHEUS" > /tmp/prometheus-verif.yml
  promtool check config /tmp/prometheus-verif.yml >/dev/null
  rm -f /tmp/prometheus-verif.yml
fi
MODIF_PROMETHEUS=0
if printf '%s\n' "$CONFIG_PROMETHEUS" | ecrire "$R/etc/prometheus/prometheus.yml" 644; then MODIF_PROMETHEUS=1; fi

# --- 4. Grafana : source de données et tableau de bord fournis par fichiers ---
if ecrire "$R/etc/grafana/provisioning/datasources/prometheus.yml" 644 <<'EOF'
apiVersion: 1
datasources:
  - name: Prometheus
    uid: prometheus
    type: prometheus
    access: proxy
    url: http://localhost:9090
    isDefault: true
EOF
then MODIF_GRAFANA=1; fi

if ecrire "$R/etc/grafana/provisioning/dashboards/resultats-bf.yml" 644 <<'EOF'
apiVersion: 1
providers:
  - name: resultats-bf
    type: file
    options:
      path: /var/lib/grafana/dashboards
EOF
then MODIF_GRAFANA=1; fi

if ecrire "$R/var/lib/grafana/dashboards/resultats-bf.json" 644 <<'EOF'
{
  "uid": "resultats-bf",
  "title": "RÉSULTATS-BF",
  "schemaVersion": 39,
  "editable": true,
  "refresh": "5s",
  "time": { "from": "now-15m", "to": "now" },
  "panels": [
    {
      "id": 1, "type": "timeseries", "title": "Débit du répartiteur (réponses par seconde)",
      "datasource": { "type": "prometheus", "uid": "prometheus" },
      "gridPos": { "h": 8, "w": 12, "x": 0, "y": 0 },
      "targets": [ { "refId": "A", "expr": "sum(rate(haproxy_server_http_responses_total[30s]))", "legendFormat": "total" } ]
    },
    {
      "id": 2, "type": "timeseries", "title": "Débit par serveur applicatif",
      "datasource": { "type": "prometheus", "uid": "prometheus" },
      "gridPos": { "h": 8, "w": 12, "x": 12, "y": 0 },
      "targets": [ { "refId": "A", "expr": "sum by (server) (rate(haproxy_server_http_responses_total[30s]))", "legendFormat": "{{server}}" } ]
    },
    {
      "id": 3, "type": "stat", "title": "Machines applicatives (1 = en ligne, 0 = disparue)",
      "datasource": { "type": "prometheus", "uid": "prometheus" },
      "gridPos": { "h": 5, "w": 24, "x": 0, "y": 8 },
      "targets": [ { "refId": "A", "expr": "up{job=\"node\",role=\"app\"}", "legendFormat": "{{nom}}" } ],
      "options": { "colorMode": "background", "textMode": "value_and_name" },
      "fieldConfig": {
        "defaults": {
          "mappings": [ { "type": "value", "options": {
            "0": { "text": "DOWN", "color": "red" },
            "1": { "text": "UP", "color": "green" } } } ],
          "thresholds": { "mode": "absolute", "steps": [ { "color": "red", "value": null }, { "color": "green", "value": 1 } ] }
        },
        "overrides": []
      }
    }
  ]
}
EOF
then MODIF_GRAFANA=1; fi

# --- 5. Démarrage des services (redémarrés seulement si un fichier a changé) ---
systemctl daemon-reload
systemctl enable --now prometheus grafana-server >/dev/null 2>&1
[ "$MODIF_PROMETHEUS" -eq 1 ] && systemctl restart prometheus
[ "$MODIF_GRAFANA" -eq 1 ] && systemctl restart grafana-server

# --- 6. Vérification ---
attendre() {   # attendre URL NOM : patiente jusqu'à 60 s
  for _ in $(seq 1 30); do
    if curl -fsS -o /dev/null "$1" 2>/dev/null; then echo "[obs] $2 répond"; return 0; fi
    sleep 2
  done
  echo "[obs] $2 ne répond pas après 60 s" >&2
  return 1
}
attendre http://localhost:9090/-/ready Prometheus
attendre http://localhost:3000/api/health Grafana
echo "[obs] tableau de bord : http://$(hostname -I | awk '{print $2}'):3000 (utilisateur admin)"