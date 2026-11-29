# RÉSULTATS-BF

Plateforme de consultation des résultats d'examens par matricule, entièrement décrite en code avec Vagrant et VirtualBox. Groupe 3.

## Prérequis

- Testé avec VirtualBox 7.1.18 et Vagrant 2.4.9
- La boîte bento/ubuntu-24.04 (version 202510.26.0) est téléchargée automatiquement au premier `vagrant up`
- 8 Go de RAM minimum
- Une connexion internet pendant la construction, pour la boîte et les paquets
- Le port 8080 du poste libre : c'est par lui qu'on accède au service

## Démarrage

```bash
git clone https://github.com/nguy-roland/resultats-bf.git
cd resultats-bf
vagrant up
```

Le premier `vagrant up` crée aussi le fichier `.env`, avec des mots de passe aléatoires. Il n'est jamais versionné.
La construction complète prend environ un quart d'heure sur notre poste, sans compter le premier téléchargement de la boîte.

Le service répond ensuite sur http://localhost:8080, par exemple : `curl "http://localhost:8080/resultat?matricule=BF000123"`.

Les deux extensions réalisées sont actives par défaut :

- E1, redondance du répartiteur : le service répond aussi sur http://192.168.58.10, l'adresse virtuelle partagée par lb1 et lb2, qui reste joignable si lb1 tombe ;
- E2, supervision : le tableau de bord Grafana est sur http://192.168.58.41:3000, avec l'utilisateur `admin` et le mot de passe `GRAFANA_ADMIN_PASSWORD` du fichier `.env`.

`EXTENSIONS=e1 vagrant up` démarre sans la supervision, et `EXTENSIONS= vagrant up` démarre le socle seul. Le choix est mémorisé pour les commandes suivantes.

## Architecture

Réseau privé : 192.168.58.0/24.

| Machine     | Rôle                                    | Adresse                       |
|-------------|-----------------------------------------|-------------------------------|
|             | Adresse virtuelle de lb1 et lb2 (E1)    | 192.168.58.10                 |
| lb1         | Répartiteur de charge                   | 192.168.58.11                 |
| lb2         | Répartiteur de secours (E1)             | 192.168.58.12                 |
| app1 … appN | Serveurs applicatifs sans état          | 192.168.58.21 à 192.168.58.29 |
| bdd1        | Base principale PostgreSQL              | 192.168.58.31                 |
| bdd2        | Réplique en flux                        | 192.168.58.32                 |
| obs         | Supervision, Prometheus et Grafana (E2) | 192.168.58.41                 |

Le nombre de serveurs applicatifs se règle avec `NB_APP`, de 2 à 9, et vaut 2 par défaut. `NB_APP=4 vagrant up` ajoute app3 et app4, et les répartiteurs se reconfigurent seuls. La valeur est mémorisée.

Pour revenir à deux serveurs, il faut d'abord détruire les serveurs en trop, puis relancer :

```bash
vagrant destroy -f app3 app4
NB_APP=2 vagrant up
```

## Exploitation

Les scripts se lancent depuis la racine du dépôt, avec bash, c'est-à-dire Git Bash sous Windows.

- Bascule de la base quand bdd1 tombe : `bash scripts/bascule.sh`. La procédure complète, avec le retour à l'état normal, est dans le dossier d'architecture, section 4.2.
- Scénarios de validation : `bash scenarios/v1.sh` à `bash scenarios/v6.sh`. Chacun affiche son verdict et enregistre son résultat brut dans `mesures/`. V2 et V3 demandent `ab` (Apache Bench).

## Arborescence

| Dossier    | Contenu                                                                 |
|------------|-------------------------------------------------------------------------|
| app/       | Service HTTP                                                            |
| config/    | Fichiers engendrés : table des nœuds, base principale après une bascule |
| scripts/   | Provisionnement, un script par rôle de machine                          |
| scenarios/ | Scénarios de validation V1 à V6                                         |
| mesures/   | Résultats bruts des scénarios                                           |
| docs/      | Dossier d'architecture et journal de bord                               |

## Équipe

| Membre                           | Rôle                              |
|----------------------------------|-----------------------------------|
| ZONGO Naboswende Guy-Roland      | Architecte réseau et répartition  |
| ZANGO Issaka Wendingoudi         | Ingénieur applicatif              |
| TAPSOBA Sandrine Pelagie         | Ingénieur données                 |
| KABORE Wendpouré Julie Stéphanie | Ingénieur essais et observabilité |