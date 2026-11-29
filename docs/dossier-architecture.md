# Dossier d'architecture : RÉSULTATS-BF

**Groupe 3**

Virtualisation et cloud computing

Année universitaire 2026-2027

| Membre | Rôle |
|---|---|
| ZONGO Naboswende Guy-Roland | Architecte réseau et répartition |
| ZANGO Issaka Wendingoudi | Ingénieur applicatif |
| TAPSOBA Sandrine Pelagie | Ingénieur données |
| KABORE Wendpouré Julie Stéphanie | Ingénieur essais et observabilité |

## 1. Contexte

<!-- Responsable : Guy-Roland -->
Chaque année, le site de publication des résultats d'examens tombe dans les minutes qui suivent l'annonce. Le programme est rarement en cause : c'est l'infrastructure qui n'a été prévue ni pour un pic de consultations, ni pour survivre à la panne d'une machine.

RÉSULTATS-BF permet à un candidat de consulter son résultat à partir de son matricule. Deux exigences non fonctionnelles guident tous nos choix. La résilience : la panne d'une machine ne doit pas interrompre le service. La scalabilité : absorber plus de trafic doit se faire en ajoutant des machines, sans réécrire la configuration.

Toute l'infrastructure est décrite en code, avec Vagrant et VirtualBox. Une seule commande, `vagrant up`, la construit sur n'importe quel poste, sans geste manuel. Chaque exigence est vérifiée par un scénario scripté, dont le résultat brut est conservé dans `mesures/`. L'application est volontairement minimale : l'enjeu est l'infrastructure autour d'elle, et la preuve qu'elle tient.

## 2. Architecture

<!-- Responsable : Guy-Roland -->

```mermaid
  flowchart TB
  hote["Poste hôte"]

  subgraph repartition["Répartition"]
    direction LR
    lb1["lb1 .11<br/>HAProxy"]
    vip(("Adresse virtuelle<br/>.10"))
    lb2["lb2 .12<br/>HAProxy de secours"]
    lb1 <-.-|"la porte"| vip
    vip -.-|"la reprend si lb1 tombe"| lb2
  end

  subgraph applications["Serveurs applicatifs"]
    app1["app1 .21"]
    app2["app2 .22"]
    appn["app3 à app9<br/>selon NB_APP"]
  end

  subgraph donnees["Données"]
    direction LR
    bdd1[("bdd1 .31<br/>base principale")]
    bdd2[("bdd2 .32<br/>réplique de secours")]
    bdd1 -->|"réplication en flux"| bdd2
  end

  obs["obs .41<br/>Prometheus et Grafana"]

  hote -->|"localhost:8080 vers lb1, ou 192.168.58.10"| repartition
  repartition -->|"tour de rôle"| applications
  applications -->|"requêtes SQL vers la base principale :<br/>bdd1, ou bdd2 après une bascule"| donnees
  repartition -.->|"métriques"| obs
  applications -.->|"métriques"| obs
  donnees -.->|"métriques"| obs

  classDef extension stroke-dasharray: 6 4
  class vip,lb2,obs extension
```

Traits pleins : le socle. Pointillés : les extensions E1 et E2. La flèche entre bdd1 et bdd2 est une copie des données, pas un chemin de requête : les serveurs applicatifs n'envoient leurs requêtes qu'à la base principale.

L'architecture reprend le socle du sujet : deux bases PostgreSQL, bdd1 principale et bdd2 réplique en flux, N serveurs applicatifs sans état, et un répartiteur HAProxy, seul point d'entrée depuis le poste. Deux extensions s'y ajoutent : E1 double le répartiteur avec lb2 et une adresse virtuelle, et E2 ajoute une machine de supervision, obs.

**Une seule source de vérité.** Toutes les machines sont décrites dans une table du Vagrantfile : nom, adresse, mémoire, rôle et, pour les répartiteurs, adresse virtuelle et priorité. À chaque commande Vagrant, cette table est écrite dans `config/noeuds.yml`, que tous les scripts de provisionnement lisent. Aucune adresse n'est donc écrite en dur dans les scripts : changer NB_APP ou activer une extension modifie la table, et tout le reste suit.

**Un provisionnement en deux temps.** Chaque machine exécute d'abord `scripts/commun.sh`, puis le script de son rôle : `bdd.sh`, `replique.sh`, `app.sh`, `lb.sh` ou `obs.sh`. Les machines démarrent dans l'ordre de la table : les bases d'abord, puis les serveurs applicatifs, les répartiteurs et, avec E2, la supervision.

**Un cache de paquets.** Le sujet impose un provisionnement adapté à une connexion lente, sans télécharger plusieurs fois la même chose. Le Vagrantfile monte donc dans chaque machine deux dossiers partagés, à la place de ceux où apt range ses paquets et ses index. La première machine télécharge, les suivantes reprennent ce qui est déjà là, et le cache, rangé sur le poste dans `.vagrant/cache-apt/`, est conservé d'une reconstruction à l'autre. Rien n'est installé sur le poste et aucune image n'est préparée à la main : tout part toujours de la boîte publique. V5 mesure 1 125 s pour une reconstruction sans ce cache, et 970 s avec (section 5).

**Les secrets.** Le fichier `.env`, qui contient les mots de passe, n'est jamais versionné (R7). Le Vagrantfile le crée au premier `vagrant up` à partir de `.env.exemple`, avec des mots de passe aléatoires, et le complète si le modèle gagne une variable. La reconstruction ne demande donc aucune intervention (R1).

### 2.1 Plan d'adressage

Le sujet attribue au groupe 3 le réseau privé 192.168.58.0/24 : le troisième octet vaut 55 plus le numéro du groupe. Chaque rôle a sa propre plage d'adresses, ce qui laisse de la place pour grandir et permet de reconnaître le rôle d'une machine à son adresse.

| Machine     | Rôle                                      | Adresse                       | Mémoire       | Statut |
|-------------|-------------------------------------------|-------------------------------|---------------|--------|
|             | Adresse virtuelle partagée par lb1 et lb2 | 192.168.58.10                 |               | E1     |
| lb1         | Répartiteur actif                         | 192.168.58.11                 | 512 Mo        | Socle  |
| lb2         | Répartiteur de secours                    | 192.168.58.12                 | 512 Mo        | E1     |
| app1 … appN | Serveurs applicatifs                      | 192.168.58.21 à 192.168.58.29 | 512 Mo chacun | Socle  |
| bdd1        | Base principale                           | 192.168.58.31                 | 768 Mo        | Socle  |
| bdd2        | Réplique en flux                          | 192.168.58.32                 | 768 Mo        | Socle  |
| obs         | Supervision                               | 192.168.58.41                 | 768 Mo        | E2     |

Le socle occupe 3 072 Mo avec deux serveurs applicatifs, et 4 352 Mo avec E1 et E2.

NB_APP est limité de 2 à 9 : un dixième serveur prendrait l'adresse .30, et un onzième celle de bdd1. Le Vagrantfile refuse toute autre valeur.

Seul lb1 expose un port vers le poste : le port 8080 du poste est renvoyé vers le port 80 de lb1 (R8). Tout le reste passe par le réseau privé : les serveurs applicatifs écoutent sur le port 8000, les bases sur le port 5432. Avec E1, le service est aussi joignable sur l'adresse virtuelle, http://192.168.58.10, qui reste valable si lb1 tombe. Vagrant ajoute de lui-même une redirection SSH pour chaque machine, mais elle n'écoute que sur 127.0.0.1 et ne sert qu'à l'administration.

## 3. Justification des choix

### 3.1 Répartition de charge et redondance du répartiteur (E1)

<!-- Responsable : Guy-Roland -->
**HAProxy, à tour de rôle.** Le répartiteur distribue les requêtes à tour de rôle entre les serveurs applicatifs. Sa configuration est engendrée par `lb.sh` à partir de `config/noeuds.yml` : une ligne `server` par nœud de rôle app, sans aucune adresse écrite en dur, comme l'exige le sujet pour R3.

**Une configuration qui suit NB_APP.** Le script du répartiteur est rejoué à chaque `vagrant up`, grâce à l'option `run: "always"` du Vagrantfile. Après `NB_APP=4 vagrant up`, les répartiteurs se reconfigurent donc tout seuls avec quatre serveurs. Le script valide la nouvelle configuration avec `haproxy -c`, la compare à l'actuelle, et ne recharge HAProxy que si elle a changé (R2). La valeur de NB_APP est mémorisée dans `.vagrant/nb_app`, pour que les commandes suivantes, comme `vagrant ssh` ou `vagrant destroy`, voient les mêmes machines que le dernier `vagrant up`. La supervision fait de même : `obs.sh` est lui aussi rejoué à chaque `vagrant up`, pour que Prometheus suive les serveurs ajoutés ou retirés.

**Une sonde de santé rapide.** HAProxy interroge `/sante` sur chaque serveur toutes les secondes, avec un délai d'une seconde. Deux échecs consécutifs écartent le serveur, deux succès le réintègrent : un serveur en panne est écarté en deux secondes environ, sous la limite de cinq secondes (R4). Les options `redispatch` et `retries 2` renvoient vers un autre serveur une requête dont la connexion a échoué, ce qui limite les erreurs vues par les clients pendant ce délai. Quand plus aucun serveur ne répond, HAProxy renvoie lui-même une page 503.

**Une capacité par serveur.** Chaque serveur applicatif ne traite que deux requêtes à la fois, une par travailleur gunicorn. HAProxy ne lui en envoie donc jamais plus de deux (`maxconn 2`) : le surplus attend dans la file de HAProxy, jusqu'à 10 s (`timeout queue`). Ce réglage vient de la campagne de mesures. Sans lui, sous la charge de V3, les requêtes s'empilaient dans la file de gunicorn, la sonde `/sante` attendait derrière elles et dépassait son délai d'une seconde. Le journal de HAProxy montrait alors app1 et app2 écartés pour « Layer7 timeout », et HAProxy, sans serveur disponible, répondait 503 à 1 472 requêtes sur 2 000 (essai de mise au point, avant correction). La sonde n'est pas soumise à `maxconn` : elle passe désormais sans attendre.

**Un serveur qui refuse les connexions est écarté aussitôt.** `maxconn` a fait apparaître un second cas. Pendant son arrêt, un serveur refuse les connexions instantanément : il garde donc toujours des places libres, et HAProxy lui envoyait toutes les requêtes, nouvelles tentatives comprises, jusqu'à ce que la sonde l'écarte. V2 a ainsi perdu 967 requêtes (essai de mise au point). Avec `observe layer4 error-limit 1 on-error mark-down`, HAProxy observe aussi le trafic réel : la première connexion refusée écarte le serveur, sans attendre la sonde. Dans la campagne finale, V2 ne perd plus que 2 requêtes sur 2 645.

**Observation.** Une page d'état, sur le port 8404 de chaque répartiteur, montre en direct l'état de chaque serveur. Le port 8405 expose les mêmes informations au format Prometheus, pour l'extension E2.

**E1 : supprimer le dernier point de défaillance unique.** Avec un seul répartiteur, la panne de lb1 coupe tout le service. lb2 tourne en permanence avec la même configuration HAProxy, et keepalived partage entre les deux l'adresse virtuelle 192.168.58.10 grâce au protocole VRRP. lb1, de priorité 150, porte l'adresse. lb2, de priorité 100, la reprend dès que lb1 cesse de s'annoncer. Les deux répartiteurs s'annoncent chaque seconde, et keepalived surveille aussi HAProxy : si HAProxy s'arrête sur lb1, lb1 abandonne l'adresse, même si la machine reste allumée.

Trois choix de mise en œuvre :

- lb1 et lb2 communiquent en unicast, d'adresse à adresse, parce que le multicast fonctionne mal sur les réseaux privés de VirtualBox ;
- l'interface du réseau privé est détectée à partir de l'adresse de la machine, car son nom dépend de la boîte utilisée : c'est `eth1` dans nos machines ;
- l'adresse virtuelle, les priorités et l'adresse de l'autre répartiteur sont lues dans la table des nœuds, si bien que lb2 utilise le même `lb.sh` que lb1.

**Des extensions activables.** La variable EXTENSIONS, mémorisée comme NB_APP, choisit les extensions actives. Les extensions réalisées sont actives par défaut, pour qu'un simple `vagrant up` reconstruise la plateforme entière. `EXTENSIONS= vagrant up` démarre le socle seul, ce que le sujet recommande pendant le développement.

### 3.2 Application

<!-- Responsable : Issaka -->
**Un service minimal, sans état.** L'application tient en moins de cent lignes de Python (`app/server.py`). C'est une application WSGI écrite avec la bibliothèque standard et `psycopg2`, servie par gunicorn. Nous n'avons pas retenu Flask : la connexion internet est lente (tout vient de paquets apt, sans pip) et chaque serveur applicatif n'a que 512 Mo. Moins de dépendances, c'est moins à télécharger et moins de mémoire.

Le service ne conserve rien : ni session, ni fichier local, ni compteur. Chaque requête ouvre sa propre connexion à la base, l'utilise et la ferme. C'est ce qui rend l'ajout ou le retrait d'un serveur indolore (exigence R3) : tous les serveurs sont interchangeables, et tout l'état vit dans PostgreSQL. Le prix à payer est une ouverture de connexion par requête. Sous forte charge, un pool de connexions serait plus efficace, mais il introduirait un état dans le processus et compliquerait la reprise après une panne de la base.

| Point d'entrée | Réponse |
|----------------|---------|
| `GET /resultat?matricule=…` | 200 avec la ligne du candidat en JSON ; 404 si le matricule n'existe pas ; 400 si le paramètre manque ; 503 si la base est indisponible |
| `GET /sante` | 200 si une vraie requête (`SELECT 1 FROM resultats LIMIT 1`) aboutit, 503 sinon |
| `GET /info` | 200 avec le nom d'hôte du serveur, en texte brut |

**Une sonde qui ne ment pas.** `/sante` interroge la vraie table : elle ne renvoie 200 que si la base répond et que la table existe. Une base arrêtée, injoignable ou pas encore initialisée donne 503. C'est cette sonde que HAProxy interroge toutes les secondes ; deux échecs écartent le serveur. Le délai de connexion du service est de 2 secondes et celui de la sonde HAProxy d'une seconde : le répartiteur renonce donc avant le service, ce qui est voulu. Quand la base est arrêtée, tous les serveurs échouent à la sonde et HAProxy répond lui-même 503, ce que demande le scénario V4.

**Des erreurs de base propres.** Le service n'ouvre aucune connexion au démarrage : il démarre donc même si la base est absente, et il réessaie à chaque requête. Nous l'avons vérifié : avec `bdd1` arrêtée, `/sante` renvoie 503 avec `{"erreur": "base indisponible"}` ; une fois `bdd1` relancée, il repasse à 200 sans toucher au serveur applicatif. Un matricule mal formé donne 404, jamais une erreur de base brute. La cause réelle d'un 503 (délai dépassé, authentification refusée, table absente) est écrite dans le journal du service (`journalctl -u resultats-bf`) et jamais dans la réponse envoyée au client.

**Un provisionnement rejouable.** `scripts/app.sh` installe les paquets apt (`python3-psycopg2`, `python3-yaml`, `gunicorn`) seulement s'ils manquent. Il lit l'adresse de `bdd1` et le port dans `config/noeuds.yml`, la même source de vérité que pour le répartiteur : aucune adresse n'est écrite en dur. Après une bascule, l'application suit la base principale : `bascule.sh` écrit l'adresse de `bdd2` dans `config/primaire`, puis rejoue le provisionnement des serveurs applicatifs, et `app.sh` relit ce fichier pour pointer vers la nouvelle base. Il vérifie d'abord que cette adresse désigne bien une base principale et non une réplique : un fichier resté d'une ancienne bascule, sur une plateforme reconstruite, est ignoré. Sans ce fichier, la base est `bdd1`. Les identifiants de la base arrivent par les variables d'environnement du Vagrantfile et sont placés dans `/etc/resultats-bf/app.env`, en droits 600 (exigence R7). Le code est copié dans `/opt/resultats-bf` plutôt que lu dans `/vagrant`, qui peut ne pas être monté quand le service démarre. Le service tourne sous un utilisateur système sans shell, écoute sur `0.0.0.0:8000` et redémarre tout seul s'il s'arrête. Le script ne remplace un fichier et ne redémarre le service que si son contenu a changé : rejouer `vagrant provision app1` deux fois de suite affiche « Service inchangé » (exigence R2).

### 3.3 Base de données et réplication

La base est PostgreSQL 16 (paquet Ubuntu 24.04), sur deux machines : bdd1 (192.168.58.31) est le primaire en lecture et écriture, bdd2 (192.168.58.32) en est une réplique en flux, promouvable. Les choix et leurs raisons :

- **Réplication en flux avec `pg_basebackup -R`.** La copie initiale se fait depuis le primaire en marche, sans l'arrêter. L'option `-R` écrit `standby.signal` et la connexion au primaire : bdd2 démarre directement en réplique, sans geste manuel (R1). Une écriture sur bdd1 est lisible sur bdd2 (R5).
- **Un rôle de réplication dédié.** `REPLICATION_USER` n'a que le droit de répliquer, et `pg_hba.conf` ne l'autorise que depuis bdd2. L'utilisateur de l'application n'est autorisé que depuis le réseau privé, en `scram-sha-256`.
- **Aucun secret dans le dépôt (R7).** Les mots de passe viennent de `.env`, transmis par le Vagrantfile. Dans le SQL ils sont lus avec `\getenv` de psql, donc absents des arguments de commande, et passés à `pg_basebackup` par `PGPASSWORD`.
- **Le mot de passe n'est donné qu'à la création du rôle.** Un `ALTER ROLE` à chaque passage recalculerait l'empreinte du mot de passe et modifierait la base à chaque `vagrant provision` : l'idempotence (R2) serait perdue.
- **Configuration dans `conf.d`, et bloc balisé dans `pg_hba.conf`.** Le fichier `conf.d/10-resultats-bf.conf` est entièrement géré par le script ; il n'est réécrit, avec un redémarrage, que s'il change. Les règles d'accès forment un bloc entre deux repères, remplacé à chaque exécution : jamais de ligne en double. Les adresses sont lues dans `config/noeuds.yml`, la même source que le Vagrantfile : rien n'est écrit en dur.
- **Un jeu de données reproductible.** La table `resultats` (`matricule` en clé primaire) reçoit 50 000 lignes par `generate_series`, seulement si elle est vide. Les valeurs sont calculées sans `random()`, pour que les mesures soient reproductibles.
- **Un marqueur contre l'effacement d'une base promue.** Après une promotion, `standby.signal` disparaît ; sans protection, un `vagrant provision bdd2` viderait la base promue. Un fichier marqueur, créé après la copie, l'interdit.
- **bdd2 est configurée comme bdd1** (écoute sur toutes les interfaces, mêmes règles pour l'application) afin que les serveurs applicatifs puissent s'y connecter après une bascule. Les données restent dans `/var/lib/postgresql`, jamais dans un dossier synchronisé.

### 3.4 Observabilité (E2)

<!-- Responsable : Stéphanie -->
L'extension E2 ajoute une machine `obs` (192.168.58.41) qui supervise la plateforme avec Prometheus, node_exporter et Grafana.

- **node_exporter** est installé sur chaque machine virtuelle et expose son processeur, sa mémoire, son disque et son réseau.
- **Prometheus** interroge régulièrement chaque machine (modèle « pull »). Il n'y a rien à configurer sur les serveurs observés en dehors de l'agent, et une machine qui s'arrête se voit au relevé suivant : la collecte échoue et la métrique `up` passe à 0.
- **Grafana** affiche ces séries dans un tableau de bord.

Le tableau de bord montre deux choses : le débit qui monte pendant une charge (V3), et un serveur applicatif qui disparaît pendant une panne (V2).

Le débit vient des statistiques de HAProxy : Prometheus lit, sur le port 8405 des répartiteurs, le nombre de réponses envoyées par chaque serveur applicatif, et Grafana en trace le taux par seconde, au total et par serveur. L'état des serveurs vient de la métrique `up` de node_exporter : quand app1 est arrêtée, son panneau passe de UP à DOWN. La source de données et le tableau de bord sont fournis par fichiers, sans aucun réglage à la main. Grafana vient de son propre dépôt et non de ceux d'Ubuntu : sa version est donc fixée, en 13.3.1, pour que chaque reconstruction installe la même.

Contrainte : `obs` demande 768 Mo de mémoire. Sur un poste de 8 Go, on peut s'en passer pendant le développement avec `EXTENSIONS=e1 vagrant up`.

## 4. Procédures d'exploitation

### 4.1 Ajout d'un serveur applicatif

<!-- Responsable : Guy-Roland -->
**Ajouter des serveurs.** Une seule valeur change : `NB_APP=4 vagrant up`. Vagrant crée app3 et app4 et les provisionne comme les autres. Les répartiteurs rejouent ensuite `lb.sh`, qui régénère la configuration de HAProxy avec quatre serveurs. Avec E2, obs rejoue aussi `obs.sh`, et Prometheus collecte les nouveaux serveurs. Aucun fichier n'est modifié à la main.

Pour vérifier, `scenarios/v1.sh` doit montrer les quatre serveurs dans la répartition, et la page d'état http://192.168.58.11:8404 doit les afficher à l'état UP.

La valeur 4 est mémorisée : les commandes suivantes, même sans variable, voient toujours quatre serveurs. NB_APP accepte les valeurs de 2 à 9, et chaque serveur ajouté demande 512 Mo de mémoire.

**Retirer des serveurs.** L'ordre compte. Il faut d'abord détruire les serveurs en trop, tant que la valeur 4 est mémorisée : `vagrant destroy -f app3 app4`. Ensuite, `NB_APP=2 vagrant up` reconfigure les répartiteurs avec deux serveurs. Dans l'ordre inverse, Vagrant ne connaîtrait plus app3 et app4, qui resteraient allumées sans être gérées.

Le retrait ne gêne pas les clients, puisque les serveurs ne gardent aucun état : HAProxy les écarte dès que leur sonde échoue.

### 4.2 Bascule de la base

**Quand l'utiliser.** bdd1 ne répond plus : `/sante` renvoie 503. bdd2 doit tourner ; bdd1 peut être éteinte.

1. Depuis la racine du dépôt, dans Git Bash : `bash scripts/bascule.sh` (sous PowerShell : `& "C:\Program Files\Git\bin\bash.exe" scripts/bascule.sh`).
2. Le script vérifie que bdd2 est une réplique (`pg_is_in_recovery()` vaut `t`). Si elle est déjà principale, il le dit et s'arrête sans erreur.
3. Il promeut bdd2 avec `SELECT pg_promote()`, puis attend que `pg_is_in_recovery()` renvoie `f`.
4. Il écrit l'adresse de bdd2 (192.168.58.32) dans `config/primaire`, fichier ignoré par Git.
5. Il rejoue le provisionnement des serveurs applicatifs : `app.sh` lit `config/primaire`, vérifie que l'adresse désigne bien une base principale, et redémarre le service vers bdd2.
6. Il affiche la durée totale.

**Durée mesurée.** Dans la campagne finale (V4, section 5), la bascule a pris 31,5 s avec toute la plateforme, reconfiguration des serveurs applicatifs comprise, et `/sante` est revenu à 200 33,6 s après l'arrêt de bdd1. Cette durée comprend plusieurs appels `vagrant ssh` et un `vagrant provision` lancés depuis le poste, qui coûtent chacun plusieurs secondes.

**Relancer le script** est sans danger : bdd2 étant déjà principale, il répond qu'il n'y a rien à faire.

**Remettre la plateforme dans son état normal.** bdd1 ne redevient pas une réplique toute seule. Il faut supprimer `config/primaire`, recréer les deux bases avec `vagrant destroy -f bdd1 bdd2` puis `vagrant up bdd1 bdd2`, et rejouer le provisionnement des serveurs applicatifs, par exemple `vagrant provision app1 app2` : sans `config/primaire`, `app.sh` les fait revenir vers bdd1. Si `vagrant up` échoue avec `VERR_ALREADY_EXISTS`, VirtualBox a laissé un dossier : supprimer `resultats-bf-bdd1` (ou `resultats-bf-bdd2`) dans le dossier `VirtualBox VMs` de l'utilisateur, puis relancer.

### 4.3 Reconstruction complète

<!-- Responsable : Stéphanie -->
**Prérequis.** VirtualBox 7.1.18 et Vagrant 2.4.9, mêmes versions pour tout le groupe. Le fichier `.env` n'a pas à être créé à la main : le Vagrantfile le crée au premier `vagrant up` à partir de `.env.exemple`, avec des mots de passe aléatoires, qui ne sont jamais versionnés (R7).

**Procédure.**
1. `vagrant destroy -f` détruit toutes les machines.
2. `vagrant up` recrée et provisionne l'ensemble, sans intervention manuelle (R1).
3. `curl http://localhost:8080/sante` permet de vérifier la plateforme.

**Mesure.** Le script `scenarios/v5.sh` enchaîne ces commandes, chronomètre l'ensemble et enregistre le résultat brut dans `mesures/v5-DATE.txt`, avec le contexte (commit, NB_APP, extensions actives). Durée mesurée : 970 s, soit 16 min 10 s, pour les sept machines avec E1 et E2, avec le cache de paquets rempli et la boîte déjà téléchargée ; 1 125 s sans le cache.

**Points d'attention.**
- La durée dépend des extensions actives et du poste : elle est notée en tête de chaque mesure.
- Les scripts doivent garder des fins de ligne LF (voir `.gitattributes`), sinon ils échouent dans les machines virtuelles.
- Le cache de paquets n'accélère que les reconstructions suivantes : sur un poste neuf, la première construction le remplit.

## 5. Résultats des scénarios

<!-- Responsable : Stéphanie -->
Campagne finale du 29 novembre 2026, sur un seul poste, un portable sous Linux avec 16 Go de mémoire, et sur le commit `3aa1c62`, avec NB_APP=2 et les extensions E1 et E2. Les six scénarios sont conformes. Chaque tableau renvoie au fichier brut correspondant, dans `mesures/`.

### V1 : répartition de la charge

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
| `bash scenarios/v1.sh` : 20 appels à `/info` | Chaque serveur reçoit sa part, écart à la moyenne d'au plus 20 % | app1 : 10, app2 : 10, écart de 0 % | conforme |

Fichier : `v1-2026-11-29-160146.txt`.

### V2 : panne d'un serveur applicatif

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
| `bash scenarios/v2.sh` : `ab` avec 20 connexions sur `/resultat` pendant 75 s, `vagrant halt app1` après 15 s | Service disponible, plus aucune erreur au-delà de 5 s | 2 requêtes perdues sur 2 645 ; 0 sonde en erreur sur 168 ; période dégradée de 0 s | conforme |

Les 2 requêtes perdues sont probablement celles qu'app1 traitait au moment de son arrêt. Fichiers : `v2-2026-11-29-160226.txt`, avec la sortie d'`ab` et les sondes à côté.

### V3 : montée en charge

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
| `ab -n 2000 -c 50` sur `/info`, NB_APP=2 puis 4 | Débit plus élevé avec 4 serveurs | 646,7 puis 750,8 requêtes par seconde (+16 %), 0 erreur | conforme |
| `ab -n 2000 -c 50` sur `/resultat?matricule=BF000123`, NB_APP=2 puis 4 | Débit plus élevé avec 4 serveurs | 42,7 puis 50,3 requêtes par seconde (+18 %), 0 erreur | conforme |

`/info` ne touche pas la base : il mesure la couche applicative seule, celle que l'on fait grandir. `/resultat` mesure le vrai service. Le gain est réel mais loin du double, comme annoncé. Toutes les machines virtuelles se partagent les processeurs d'un seul poste, bdd1 reste unique, et chaque requête sur `/resultat` ouvre sa propre connexion à la base : ce sont probablement ces trois faits qui limitent le gain. Fichiers : `v3-n2-2026-11-29-160646.txt` et `v3-n2-2026-11-29-160649.txt`, puis `v3-n4-2026-11-29-161341.txt` et `v3-n4-2026-11-29-161344.txt`.

### V4 : panne de la base

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
| `bash scenarios/v4.sh` (départ) | `/sante` renvoie 200 | 200 | conforme |
| `vagrant halt bdd1` | bdd1 arrêtée | arrêtée en 11,3 s | conforme |
| Sondes de `/sante` toutes les 0,5 s | 503 non vide, jamais de page blanche ni d'erreur de connexion | 69 sondes en 503 non vide, 0 anomalie | conforme |
| `bash scripts/bascule.sh` | bdd2 promue, serveurs applicatifs reconfigurés | bascule terminée en 31,5 s | conforme |
| Retour du 200 sur `/sante` | 200 après la bascule | 200 à 33,6 s après l'arrêt de bdd1 | conforme |

Fichier : `v4-2026-11-29-163326.txt`.

### V5 : reconstruction

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
| `bash scenarios/v5.sh`, avant l'ajout du cache de paquets | Plateforme fonctionnelle sans intervention, durée totale mesurée | 1 125 s ; `/sante` renvoie 200 | conforme |
| `bash scenarios/v5.sh`, code final, cache rempli | Plateforme fonctionnelle sans intervention, durée totale mesurée | 970 s, soit 16 min 10 s ; `/sante` renvoie 200 | conforme |

La durée comprend la destruction et la reconstruction des sept machines. Fichiers : `v5-2026-11-29-1211.txt` et `v5-2026-11-29-1639.txt`.

### V6 : panne du répartiteur (E1)

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
| `bash scenarios/v6.sh` : sondes de `/info` sur 192.168.58.10, `vagrant halt lb1` | Service joignable à la même adresse en moins de 5 s | 1 sonde en échec sur 89 ; interruption maximale de 1,4 s ; adresse virtuelle portée par lb2 | conforme |

Fichier : `v6-2026-11-29-162609.txt`.

## 6. Limites connues et ce que nous ferions autrement

<!-- Responsables : tous, une ou deux limites chacun -->
**Base de données**

- **Pas de slot de réplication.** `pg_basebackup` n'en crée pas : si bdd2 reste éteinte assez longtemps, bdd1 recycle ses journaux et la réplique ne peut plus rattraper son retard ; il faut alors la recopier entièrement. Un slot évite cela, mais fait grossir les journaux de bdd1 si la réplique ne revient jamais, jusqu'à remplir son disque. Nous avons choisi la simplicité, sans mesurer le délai après lequel la réplique décroche.
- **bdd1 ne redevient pas une réplique après la bascule.** Si elle redémarrait telle quelle, deux bases se croiraient principales. Nous remettons l'état normal en recréant bdd1 et bdd2 (voir 4.2). Nous ferions autrement avec un script de retour qui resynchronise l'ancienne base depuis la nouvelle (`pg_rewind` ou nouvelle copie).

**Répartition et infrastructure**

- **Une reconstruction longue au regard de la démonstration.** V5 mesure 970 s avec le cache, soit 16 minutes sur les 20 de la démonstration. Les sept machines sont créées l'une après l'autre : avec VirtualBox, Vagrant ne sait pas les créer en parallèle. Avec plus de temps, nous lancerions en parallèle les groupes indépendants : les bases, les serveurs applicatifs, les répartiteurs et la supervision.
- **Des arrêts de machines de durée inégale.** Pendant la campagne, `vagrant halt` a pris 11 s pour lb1 et pour bdd1, mais 71 s pour app1 : son arrêt propre n'aboutit pas, et Vagrant force l'extinction au bout d'une minute. Pendant le développement, nous avions observé 60 à 70 s sur toutes les machines. Les scénarios mesurent l'interruption du service et non la durée de la commande : leurs résultats n'en dépendent pas.
- **Une capacité réglée à la main.** `maxconn 2` dans `lb.sh` correspond aux deux travailleurs gunicorn de `app.sh` : si l'on change leur nombre, il faut changer aussi cette valeur. Avec plus de temps, nous la lirions dans la table des nœuds, comme le port des serveurs.
- **Un accès depuis le poste qui dépend de lb1.** La redirection `localhost:8080` passe par lb1 seul : si lb1 tombe, elle tombe avec lui. Seule l'adresse virtuelle d'E1 survit à la panne. En production, c'est cette adresse virtuelle, ou un nom DNS qui pointe vers elle, qu'on publierait.

**Application**

- **Des serveurs applicatifs à l'étroit dans 512 Mo.** Sur le poste de développement, où plusieurs machines virtuelles se partagent la mémoire, nous avons observé l'utilisation du swap, et un travailleur gunicorn a été tué une fois après un dépassement de délai. Avec plus de temps, nous mesurerions la mémoire réellement consommée pour dimensionner les machines.
- **Une connexion à la base par requête.** C'est le prix de l'absence d'état (voir 3.2). Avec deux serveurs, `/resultat` sert 42,7 requêtes par seconde, contre 646,7 pour `/info`, qui ne touche pas la base (V3). Sous forte charge, un gestionnaire de connexions placé devant la base, comme PgBouncer, réduirait ce coût sans réintroduire d'état dans les serveurs applicatifs.

**Essais**

- **Un seul poste, une seule série.** Toute la campagne a tourné sur un seul poste, et chaque configuration de V3 n'a été mesurée qu'une fois. Les chiffres valent pour ce poste. La comparaison entre 2 et 4 serveurs reste valable, puisqu'elle est faite dans les mêmes conditions, mais un écart de quelques pourcents pourrait venir du bruit de mesure. Avec plus de temps, nous répéterions chaque mesure et retiendrions la médiane.
- **Un client de charge sur le même poste.** `ab` tourne sur le poste qui héberge les machines virtuelles : il leur prend une part du processeur pendant qu'il les mesure. Un client placé sur une autre machine donnerait des débits plus fidèles.


## 7. Conclusion

<!-- Responsable : Guy-Roland -->
La plateforme répond aux deux exigences qui la motivent. Elle résiste à la panne de chaque type de machine : la perte d'un serveur applicatif coûte 2 requêtes sur 2 645 (V2), celle du répartiteur 1,4 s d'interruption grâce à l'adresse virtuelle (V6), et celle de la base se règle par une bascule scriptée en 31,5 s, pendant laquelle le service répond proprement 503 (V4). Elle grandit en changeant une seule valeur : `NB_APP=4 vagrant up` ajoute deux serveurs, et les répartiteurs comme la supervision se reconfigurent sans aucune modification à la main (V3). Enfin, elle se reconstruit entièrement d'une seule commande, sans intervention (V5).

La campagne de mesures a aussi servi de test. Elle a révélé deux défauts de configuration du répartiteur sous charge, invisibles pendant le développement, que nous avons compris à partir des journaux de HAProxy, corrigés, puis mesurés de nouveau. Les limites qui restent sont connues, et la section 6 indique comment nous les lèverions.