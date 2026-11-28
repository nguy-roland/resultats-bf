# Dossier d'architecture : RÉSULTATS-BF

Groupe 3 : ZONGO Naboswende Guy-Roland, ZANGO Issaka Wendingoudi, TAPSOBA Sandrine Pelagie, KABORE Wendpouré Julie Stéphanie.

<!-- Chaque section indique son responsable. Remplacez « À rédiger » par votre texte, dans votre branche, puis ouvrez une pull request. -->

## 1. Contexte

<!-- Responsable : Guy-Roland -->
À rédiger.

## 2. Architecture

<!-- Responsable : Guy-Roland -->

```mermaid
flowchart LR
  hote[Poste hôte] -->|localhost:8080| lb1
  hote -->|192.168.58.10 avec E1| vip((Adresse virtuelle .10))
  vip --- lb1[lb1 HAProxy .11]
  vip -.-> lb2[lb2 HAProxy secours .12]
  lb1 --> app1[app1 .21]
  lb1 --> app2[app2 .22]
  lb2 -.-> app1
  lb2 -.-> app2
  app1 --> bdd1[(bdd1 PostgreSQL primaire .31)]
  app2 --> bdd1
  bdd1 -->|réplication en flux| bdd2[(bdd2 réplique .32)]
```

### 2.1 Plan d'adressage

À rédiger.

## 3. Justification des choix

### 3.1 Répartition de charge et redondance du répartiteur (E1)

<!-- Responsable : Guy-Roland -->
À rédiger.

### 3.2 Application

<!-- Responsable : Issaka -->
**Un service minimal, sans état.** L'application tient en moins de cent lignes de Python (`app/server.py`). C'est une application WSGI écrite avec la bibliothèque standard et `psycopg2`, servie par gunicorn. Nous n'avons pas retenu Flask : la connexion est lente (tout vient de paquets apt, sans pip) et chaque serveur applicatif n'a que 512 Mo. Moins de dépendances, c'est moins à télécharger et moins de mémoire.

Le service ne conserve rien : ni session, ni fichier local, ni compteur. Chaque requête ouvre sa propre connexion à la base, l'utilise et la ferme. C'est ce qui rend l'ajout ou le retrait d'un serveur indolore (exigence R3) : tous les serveurs sont interchangeables, et tout l'état vit dans PostgreSQL. Le prix à payer est une ouverture de connexion par requête. Sous forte charge, un pool de connexions serait plus efficace, mais il introduirait un état dans le processus et compliquerait la reprise après une panne de la base.

| Point d'entrée | Réponse |
|----------------|---------|
| `GET /resultat?matricule=…` | 200 avec la ligne du candidat en JSON ; 404 si le matricule n'existe pas ; 400 si le paramètre manque ; 503 si la base est indisponible |
| `GET /sante` | 200 si une vraie requête (`SELECT 1 FROM resultats LIMIT 1`) aboutit, 503 sinon |
| `GET /info` | 200 avec le nom d'hôte du serveur, en texte brut |

**Une sonde qui ne ment pas.** `/sante` interroge la vraie table : elle ne renvoie 200 que si la base répond et que la table existe. Une base arrêtée, injoignable ou pas encore initialisée donne 503. C'est cette sonde que HAProxy interroge toutes les secondes ; deux échecs écartent le serveur. Le délai de connexion du service est de 2 secondes et celui de la sonde HAProxy d'une seconde : le répartiteur renonce donc avant le service, ce qui est voulu. Quand la base est arrêtée, tous les serveurs échouent à la sonde et HAProxy répond lui-même 503, ce que demande le scénario V4.

**Des erreurs de base propres.** Le service n'ouvre aucune connexion au démarrage : il démarre donc même si la base est absente, et il réessaie à chaque requête. Nous l'avons vérifié : avec `bdd1` arrêtée, `/sante` renvoie 503 avec `{"erreur": "base indisponible"}` ; une fois `bdd1` relancée, il repasse à 200 sans toucher au serveur applicatif. Un matricule mal formé donne 404, jamais une erreur de base brute. La cause réelle d'un 503 (délai dépassé, authentification refusée, table absente) est écrite dans le journal du service (`journalctl -u resultats-bf`) et jamais dans la réponse envoyée au client.

**Un provisionnement rejouable.** `scripts/app.sh` installe les paquets apt (`python3-psycopg2`, `python3-yaml`, `gunicorn`) seulement s'ils manquent. Il lit l'adresse de `bdd1` et le port dans `config/noeuds.yml`, la même source de vérité que pour le répartiteur : aucune adresse n'est écrite en dur. Après une bascule, l'application suit la base principale : `bascule.sh` écrit l'adresse de `bdd2` dans `config/primaire`, puis rejoue le provisionnement des serveurs applicatifs, et `app.sh` relit ce fichier pour pointer vers la nouvelle base. Il vérifie d'abord que cette adresse désigne bien une base principale et non une réplique : un fichier resté d'une ancienne bascule, sur une plateforme reconstruite, est ignoré. Sans ce fichier, la base est `bdd1`. Les identifiants de la base arrivent par les variables d'environnement du Vagrantfile et sont placés dans `/etc/resultats-bf/app.env`, en droits 600 (exigence R7). Le code est copié dans `/opt/resultats-bf` plutôt que lu dans `/vagrant`, qui peut ne pas être monté quand le service démarre. Le service tourne sous un utilisateur système sans shell, écoute sur `0.0.0.0:8000` et redémarre tout seul s'il s'arrête. Le script ne remplace un fichier et ne redémarre le service que si son contenu a changé : rejouer `vagrant provision app1` deux fois de suite affiche « Service inchangé » (exigence R2).

**Limites observées.** Sur le poste de développement, où plusieurs machines virtuelles se partagent la mémoire, les réponses de `/sante` ont varié de 0,09 s à 1,45 s sur douze essais, et un travailleur gunicorn a été tué une fois après un dépassement de délai. Ces écarts viennent de la charge de ce poste : sur la machine des mesures, `/sante` répond en 20 ms environ. La mémoire de 512 Mo reste juste : nous avons observé l'utilisation du swap sur le poste de développement. Sur une machine chargée, une réponse de plus d'une seconde peut être comptée comme un échec par la sonde HAProxy, ce qui est à garder en tête pour les scénarios V2 et V3.

### 3.3 Base de données et réplication

La base est PostgreSQL 16 (paquet Ubuntu 24.04), sur deux machines : bdd1 (192.168.58.31) est le primaire en lecture et écriture, bdd2 (192.168.58.32) en est une réplique en flux, promouvable. Les choix et leurs raisons :

- **Réplication en flux avec `pg_basebackup -R`.** La copie initiale se fait depuis le primaire en marche, sans l'arrêter. L'option `-R` écrit `standby.signal` et la connexion au primaire : bdd2 démarre directement en réplique, sans geste manuel (R1). Une écriture sur bdd1 est lisible sur bdd2 (R5).
- **Un rôle de réplication dédié.** `REPLICATION_USER` n'a que le droit de répliquer, et `pg_hba.conf` ne l'autorise que depuis bdd2. L'utilisateur de l'application n'est autorisé que depuis le réseau privé, en `scram-sha-256`.
- **Aucun secret dans le dépôt (R7).** Les mots de passe viennent de `.env`, transmis par le Vagrantfile. Dans le SQL ils sont lus avec `\getenv` de psql, donc absents des arguments de commande, et passés à `pg_basebackup` par `PGPASSWORD`.
- **Le mot de passe n'est donné qu'à la création du rôle.** Un `ALTER ROLE` à chaque passage recalculerait l'empreinte du mot de passe et modifierait la base à chaque `vagrant provision` : l'idempotence (R2) serait perdue.
- **Configuration dans `conf.d`, et bloc balisé dans `pg_hba.conf`.** Le fichier `conf.d/10-resultats-bf.conf` est entièrement géré par le script ; il n'est réécrit, avec un redémarrage, que s'il change. Les règles d'accès forment un bloc entre deux repères, remplacé à chaque exécution : jamais de ligne en double. Les adresses sont lues dans `config/noeuds.yml`, la même source que le Vagrantfile : rien n'est écrit en dur.
- **Un jeu de données reproductible.** La table `resultats` (`matricule` en clé primaire) reçoit 50 000 lignes par `generate_series`, seulement si elle est vide. Les valeurs sont calculées sans `random()`, pour que les mesures soient reproductibles.
- **Un marqueur contre l'effacement d'une base promue.** Après une promotion, `standby.signal` disparaît ; sans protection, un `vagrant provision bdd2` viderait la base promue. Un fichier marqueur, créé après la copie, l'interdit.
- **bdd2 est configurée comme bdd1** (écoute sur toutes les interfaces, mêmes règles pour l'application) afin que les serveurs applicatifs puissent s'y connecter après une bascule. Les données restent dans `/var/lib/postgresql`, jamais dans un dossier synchronisé..

### 3.4 Observabilité (E2)

<!-- Responsable : Stéphanie -->
À rédiger.

## 4. Procédures d'exploitation

### 4.1 Ajout d'un serveur applicatif

<!-- Responsable : Guy-Roland -->
À rédiger.

### 4.2 Bascule de la base

**Quand l'utiliser.** bdd1 ne répond plus : `/sante` renvoie 503. bdd2 doit tourner ; bdd1 peut être éteinte.

1. Depuis la racine du dépôt, dans Git Bash : `bash scripts/bascule.sh` (sous PowerShell : `& "C:\Program Files\Git\bin\bash.exe" scripts/bascule.sh`).
2. Le script vérifie que bdd2 est une réplique (`pg_is_in_recovery()` vaut `t`). Si elle est déjà principale, il le dit et s'arrête sans erreur.
3. Il promeut bdd2 avec `SELECT pg_promote()`, puis attend que `pg_is_in_recovery()` renvoie `f`.
4. Il écrit l'adresse de bdd2 (192.168.58.32) dans `config/primaire`, fichier ignoré par Git que doit lire `scripts/app.sh` pour faire pointer les serveurs applicatifs vers la nouvelle base.
5. Il affiche la durée totale.

**Durée mesurée.** 26,5 s avec seulement bdd1 et bdd2 allumées ; 34,5 s dans le scénario V4, avec toute la plateforme. Ces durées comprennent trois appels `vagrant ssh` depuis l'hôte, qui coûtent chacun plusieurs secondes sous Windows. La promotion elle-même n'a pas été chronométrée séparément.

**Relancer le script** est sans danger : bdd2 étant déjà principale, il répond qu'il n'y a rien à faire.
**Faire relire la nouvelle adresse aux serveurs applicatifs.** Dans la version actuelle de `scripts/app.sh`, le fichier `config/primaire` n'est pas encore lu : les serveurs applicatifs continuent de viser bdd1 après la bascule et `/sante` reste en 503 (voir V4). Cette étape sera décrite quand la partie applicative aura été fusionnée.

**Remettre la plateforme dans son état normal.
** bdd1 ne redevient pas une réplique toute seule. Il faut supprimer `config/primaire`, puis recréer les deux bases : `vagrant destroy -f bdd1 bdd2`, puis `vagrant up bdd1 bdd2`. Le retour des serveurs applicatifs vers bdd1 dépendra de la même lecture de `config/primaire` et sera décrit avec la partie applicative.. Si `vagrant up` échoue avec `VERR_ALREADY_EXISTS`, VirtualBox a laissé un dossier : supprimer `resultats-bf-bdd1` (ou `resultats-bf-bdd2`) dans le dossier `VirtualBox VMs` de l'utilisateur, puis relancer.
### 4.3 Reconstruction complète

<!-- Responsable : Stéphanie -->
À rédiger.

## 5. Résultats des scénarios

<!-- Un tableau par scénario. Le fichier brut correspondant est dans mesures/. -->

### V1 : répartition de la charge

<!-- Responsable : Guy-Roland -->

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
|          |         |        |         |

### V2 : panne d'un serveur applicatif

<!-- Responsable : Stéphanie -->

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
|          |         |        |         |

### V3 : montée en charge

<!-- Responsable : Stéphanie -->

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
|          |         |        |         |

### V4 : panne de la base

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
| `bash scenarios/v4.sh` (départ) | `/sante` renvoie 200 | 200 | conforme |
| `vagrant halt bdd1` | bdd1 arrêtée | arrêtée en 57,9 s | conforme |
| Sondes de `/sante` toutes les 0,5 s | 503 non vide, jamais de page blanche ni d'erreur de connexion | 114 sondes : 114 en 503 non vide, 0 anomalie | conforme |
| `bash scripts/bascule.sh` | bdd2 promue, adresse dans `config/primaire` | promue en 34,5 s (26,5 s avec 2 VM) | conforme |
| Retour du 200 sur `/sante` | 200 après la bascule | non observé en 60 s | non conforme (en attente de la partie app) |

### V5 : reconstruction

<!-- Responsable : Stéphanie -->

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
|          |         |        |         |

### V6 : panne du répartiteur (E1)

<!-- Responsable : Stéphanie -->

| Commande | Attendu | Obtenu | Verdict |
|----------|---------|--------|---------|
|          |         |        |         |

## 6. Limites connues et ce que nous ferions autrement

<!-- Responsables : tous, une ou deux limites chacun -->
**Base de données**

- **Pas de slot de réplication.** `pg_basebackup` n'en crée pas : si bdd2 reste éteinte assez longtemps, bdd1 recycle ses journaux et la réplique ne peut plus rattraper son retard ; il faut alors la recopier entièrement. Un slot évite cela, mais fait grossir les journaux de bdd1 si la réplique ne revient jamais, jusqu'à remplir son disque. Nous avons choisi la simplicité, sans mesurer le délai après lequel la réplique décroche.
- **bdd1 ne redevient pas une réplique après la bascule.** Si elle redémarrait telle quelle, deux bases se croiraient principales. Nous remettons l'état normal en recréant bdd1 et bdd2 (voir 4.2). Nous ferions autrement avec un script de retour qui resynchronise l'ancienne base depuis la nouvelle (`pg_rewind` ou nouvelle copie).

À rédiger : limites de l'application, du répartiteur et des essais (une ou deux chacun).