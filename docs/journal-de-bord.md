# Journal de bord : RÉSULTATS-BF

**Groupe 3**

Virtualisation et cloud computing

Année universitaire 2026-2027

## 1. Répartition des rôles

Chaque membre a tenu un rôle du sujet, et chacun a fait au moins un commit significatif hors de son domaine, comme l'exige la rotation.

| Membre | Rôle | Contributions principales | Hors domaine |
|---|---|---|---|
| ZONGO Naboswende Guy-Roland | Architecte réseau et répartition, coordination | Dépôt et règles de travail, Vagrantfile, répartiteur HAProxy, E1 (lb2, keepalived), cache apt, revue des pull requests | `scenarios/v1.sh`, `scenarios/v6.sh` |
| ZANGO Issaka Wendingoudi | Ingénieur applicatif | Service HTTP, `app.sh`, suivi de la base principale après une bascule | `scenarios/v2.sh`, relance des serveurs applicatifs dans `bascule.sh` |
| TAPSOBA Sandrine Pelagie | Ingénieur données | PostgreSQL, jeu de données, réplication, `bascule.sh` | `scenarios/v4.sh` |
| KABORE Wendpouré Julie Stéphanie | Ingénieur essais et observabilité | V3 et V5, E2 (Prometheus, Grafana, node_exporter) | `commun.sh` (noms des machines) |

Toutes les modifications sont passées par une branche et une pull request relue avant fusion. La branche `main` est protégée.

## 2. Décisions prises et pourquoi

- **Une seule source de vérité.** Toutes les machines sont décrites dans une table du Vagrantfile, écrite dans `config/noeuds.yml` et lue par tous les scripts. Ainsi, aucune adresse n'est écrite en dur, et changer NB_APP reconfigure tout le reste (R3).
- **Des secrets créés automatiquement.** Le Vagrantfile crée le `.env` avec des mots de passe aléatoires. La reconstruction ne demande donc aucun geste (R1), et aucun secret n'entre dans le dépôt (R7).
- **E1 et E2 comme extensions.** E1 supprime le dernier point de défaillance unique, le répartiteur. E2 rend visibles les essais de charge et de panne. Les deux s'activent par la variable EXTENSIONS, ce qui permet de travailler sur le socle seul pendant le développement.
- **Une application sans Flask.** Le service utilise la bibliothèque standard et `psycopg2`, installés par apt. Ce choix évite pip sur une connexion lente et économise la mémoire des serveurs, qui n'ont que 512 Mo.
- **Une bascule scriptée plutôt qu'automatique.** `bascule.sh` promeut la réplique, puis fait relire la nouvelle adresse aux serveurs applicatifs. C'est plus simple à vérifier qu'un gestionnaire de bascule automatique, et le sujet demande une procédure.
- **Des mesures brutes et vérifiables.** Chaque scénario écrit sa sortie dans `mesures/`, avec le commit, NB_APP et les extensions en tête. Seules les mesures de la campagne finale sont versionnées. Elles ont toutes été prises sur un même poste, avec le même code.

## 3. Difficultés rencontrées et comment elles ont été levées

- **Des postes hôtes différents.** Le groupe travaille sous Windows et sous Linux. Les fins de ligne Windows cassaient les scripts dans les machines : `.gitattributes` impose des fins de ligne LF, et les scripts retirent les retours chariot en lisant `noeuds.yml`. Les scripts lancés depuis le poste, comme `bascule.sh`, lisent la table avec awk plutôt qu'avec Python, absent de certains postes.
- **V1 non conforme au premier essai.** Un serveur tout juste démarré n'est mis en service par HAProxy qu'après deux sondes réussies. Le scénario attend donc maintenant que tous les serveurs répondent avant de mesurer.
- **V4 non conforme tant que l'application ne suivait pas la bascule.** Après la promotion de bdd2, les serveurs visaient toujours bdd1. Nous avons fait lire à `app.sh` l'adresse écrite par `bascule.sh`, ignoré cette adresse quand elle désigne une réplique, et ajouté la relance des serveurs à la bascule. V4 est passé conforme.
- **Des 503 sous charge.** Pendant la campagne, V3 sur `/resultat` a renvoyé 1 472 erreurs sur 2 000 requêtes. La taille des réponses, 107 octets, désignait la page 503 de HAProxy, et son journal montrait les deux serveurs écartés pour « Layer7 timeout » : la sonde attendait derrière les requêtes empilées dans gunicorn. Nous avons limité à deux le nombre de requêtes simultanées par serveur (`maxconn 2`).
- **Un effet de bord de cette correction.** V2 a ensuite perdu 967 requêtes : pendant son arrêt, app1 refusait les connexions instantanément, gardait donc des places libres et attirait toutes les requêtes. HAProxy écarte maintenant un serveur dès la première connexion refusée (`observe layer4`). V2 ne perd plus que 2 requêtes sur 2 645.
- **Une reconstruction lente.** La première mesure de V5 donnait 1 125 s, alors que le sujet impose de ne pas télécharger plusieurs fois la même chose. Un cache apt partagé entre les machines l'a ramenée à 970 s. Chaque correction a été suivie d'une nouvelle campagne complète, pour que toutes les mesures finales portent sur le même code.