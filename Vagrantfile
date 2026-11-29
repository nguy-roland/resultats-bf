require 'yaml'
require 'fileutils'
require 'securerandom'

GROUPE        = 3
RESEAU        = "192.168.#{55 + GROUPE}"
BOITE         = "bento/ubuntu-24.04"
VERSION_BOITE = "202510.26.0"
RACINE        = File.dirname(__FILE__)

# NB_APP : la valeur passée en variable d'environnement, sinon la dernière utilisée, sinon 2.
# Elle est mémorisée pour que ssh, provision et destroy voient les mêmes machines que le dernier up.
FICHIER_NB_APP = File.join(RACINE, ".vagrant", "nb_app")
NB_APP = (ENV['NB_APP'] || (File.read(FICHIER_NB_APP) if File.exist?(FICHIER_NB_APP)) || 2).to_i

# Au-delà de 9, app10 prendrait .30 et app11 l'adresse de bdd1 (.31).
unless (2..9).include?(NB_APP)
  abort "NB_APP doit être compris entre 2 et 9 (reçu : #{NB_APP})."
end
FileUtils.mkdir_p(File.dirname(FICHIER_NB_APP))
File.write(FICHIER_NB_APP, NB_APP.to_s)


# EXTENSIONS : liste séparée par des virgules (e1, e2), mémorisée comme NB_APP.
# Par défaut, toutes les extensions réalisées ; EXTENSIONS= vagrant up démarre le socle seul.
FICHIER_EXTENSIONS = File.join(RACINE, ".vagrant", "extensions")
EXTENSIONS = (ENV['EXTENSIONS'] || (File.read(FICHIER_EXTENSIONS) if File.exist?(FICHIER_EXTENSIONS)) || "e1,e2")
  .split(",").map(&:strip).reject(&:empty?)
EXTENSIONS_INCONNUES = EXTENSIONS - ["e1", "e2"]
unless EXTENSIONS_INCONNUES.empty?
  abort "Extension inconnue : #{EXTENSIONS_INCONNUES.join(', ')} (connues : e1, e2)."
end
File.write(FICHIER_EXTENSIONS, EXTENSIONS.join(","))

# Source unique de vérité : les VM et la configuration du répartiteur
# sont engendrées à partir de cette table.
NOEUDS = []
NOEUDS << { "nom" => "bdd1", "ip" => "#{RESEAU}.31", "memoire" => 768, "role" => "bdd" }
NOEUDS << { "nom" => "bdd2", "ip" => "#{RESEAU}.32", "memoire" => 768, "role" => "replique" }
(1..NB_APP).each do |numero|
NOEUDS << { "nom" => "app#{numero}", "ip" => "#{RESEAU}.#{20 + numero}", "memoire" => 512, "role" => "app", "port" => 8000 }
end
NOEUDS << { "nom" => "lb1", "ip" => "#{RESEAU}.11", "memoire" => 512, "role" => "lb" }


# E1 : lb2 en secours, et une adresse virtuelle partagée par VRRP (keepalived).
if EXTENSIONS.include?("e1")
  ADRESSE_VIRTUELLE = "#{RESEAU}.10"
  NOEUDS.last.merge!("vip" => ADRESSE_VIRTUELLE, "priorite" => 150)
  NOEUDS << { "nom" => "lb2", "ip" => "#{RESEAU}.12", "memoire" => 512, "role" => "lb",
              "vip" => ADRESSE_VIRTUELLE, "priorite" => 100 }
end

# E2 : machine de supervision (Prometheus et Grafana).
if EXTENSIONS.include?("e2")
  NOEUDS << { "nom" => "obs", "ip" => "#{RESEAU}.41", "memoire" => 768, "role" => "obs" }
end


# Les scripts de provisionnement liront ce fichier dans /vagrant/config/noeuds.yml
FileUtils.mkdir_p(File.join(RACINE, "config"))
File.write(File.join(RACINE, "config", "noeuds.yml"), NOEUDS.to_yaml)

# Secrets : au premier lancement, le .env est créé depuis .env.exemple
# avec un mot de passe aléatoire à la place de chaque "a_remplacer".
FICHIER_ENV = File.join(RACINE, ".env")
unless File.exist?(FICHIER_ENV)
  modele = File.read(File.join(RACINE, ".env.exemple"), encoding: "UTF-8")
  File.write(FICHIER_ENV, modele.gsub("a_remplacer") { SecureRandom.alphanumeric(20) })
  File.chmod(0600, FICHIER_ENV)
end

# Variables ajoutées au modèle après la création du .env : on les complète.
LIGNES_MODELE = File.readlines(File.join(RACINE, ".env.exemple"), chomp: true, encoding: "UTF-8")
  .reject { |ligne| ligne.strip.empty? || ligne.start_with?("#") }
CLES_PRESENTES = File.readlines(FICHIER_ENV, chomp: true, encoding: "UTF-8").map { |ligne| ligne.split("=", 2).first }
LIGNES_MANQUANTES = LIGNES_MODELE.reject { |ligne| CLES_PRESENTES.include?(ligne.split("=", 2).first) }
unless LIGNES_MANQUANTES.empty?
  contenu_actuel = File.read(FICHIER_ENV, encoding: "UTF-8")
  File.open(FICHIER_ENV, "a") do |fichier|
    fichier.puts unless contenu_actuel.end_with?("\n")
    LIGNES_MANQUANTES.each { |ligne| fichier.puts(ligne.gsub("a_remplacer") { SecureRandom.alphanumeric(20) }) }
  end
end

# Variables du .env, transmises plus tard aux scripts de provisionnement.
SECRETS = File.readlines(FICHIER_ENV, chomp: true, encoding: "UTF-8")
  .reject { |ligne| ligne.strip.empty? || ligne.start_with?("#") }
  .map { |ligne| ligne.split("=", 2) }
  .to_h

Vagrant.configure("2") do |config|
  config.vm.box              = BOITE
  config.vm.box_version      = VERSION_BOITE
  config.vm.box_check_update = false

  NOEUDS.each do |noeud|
    config.vm.define noeud["nom"] do |machine|
      machine.vm.hostname = noeud["nom"]
      machine.vm.network "private_network", ip: noeud["ip"]
      # Paquets et index apt partagés entre les machines et conservés d'une reconstruction à l'autre :
      # chaque fichier n'est téléchargé qu'une fois, comme l'impose le sujet pour une connexion lente.
      machine.vm.synced_folder File.join(RACINE, ".vagrant", "cache-apt", "paquets"), "/var/cache/apt/archives",
        create: true, mount_options: ["dmode=777", "fmode=666"]
      machine.vm.synced_folder File.join(RACINE, ".vagrant", "cache-apt", "listes"), "/var/lib/apt/lists",
        create: true, mount_options: ["dmode=777", "fmode=666"]
      # Seul lb1 expose un port vers l'hôte (R8) ; avec E1, on passe par l'adresse virtuelle.
      if noeud["nom"] == "lb1"
        machine.vm.network "forwarded_port", guest: 80, host: 8080
      end
      machine.vm.provider "virtualbox" do |virtualbox|
        virtualbox.name   = "resultats-bf-#{noeud['nom']}"
        virtualbox.memory = noeud["memoire"]
        virtualbox.cpus   = 1
      end

      # Socle commun à toutes les machines, puis script propre au rôle.
      machine.vm.provision "shell", path: "scripts/commun.sh", env: SECRETS
      
      # Le répartiteur et la supervision se reconfigurent à chaque vagrant up, pour suivre NB_APP (R3).
      machine.vm.provision "shell", path: "scripts/#{noeud['role']}.sh", env: SECRETS,
        run: ["lb", "obs"].include?(noeud["role"]) ? "always" : "once"
    end
  end
end