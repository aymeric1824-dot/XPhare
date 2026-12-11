#region Aide
# Aide de l'outil (entrée « Aide » de l'arborescence, touche F1) : tutoriel « Premier panier pas à pas », puis guide
# par thème. Même contenu en page imprimable (bouton), pour le partager. Chaque thème : titre, icône, et des fiches
# « titre · texte » (une fiche par ligne, précédée d'une virgule : sans elle, PowerShell aplatit la liste).
#
# À METTRE À JOUR À CHAQUE ÉVOLUTION DE L'OUTIL : tutoriel et fiches doivent décrire l'outil tel qu'il est (bouton
# renommé ou ajouté, étape nouvelle, question posée au lancement, comportement changé). Chaque libellé cité
# « entre guillemets » dans le tutoriel doit exister dans l'outil. L'aide s'adresse aux techniciens : elle ne parle pas
# des outils internes de développement (suite de tests), auxquels ils n'ont pas accès.
$HelpTopics = @(
    @{ Title = 'Premier panier pas à pas'; Glyph = 'E8FD'; Tutorial = $true; Items = @(
        , @('0 · Préparer la clé', "Sur la clé, un dossier (Utilitaires par exemple) avec l'outil : XPhare.cmd et XPhare.ps1, et XPhare_Catalogue.csv (listes modifiables).`nÀ côté, des sous-dossiers à votre idée pour les installateurs (.exe, .msi), pilotes (.inf), scripts et raccourcis : chaque sous-dossier devient un dossier dans l'outil.`nLes dossiers de la racine de la clé dont le nom commence par « Préparation POSTE » (fichiers propres à un client) apparaissent aussi dans l'outil, même lancé depuis C:\Utilitaires tant que la clé est branchée.`nPiège : la clé doit rester modifiable, l'outil y dépose les fiches, les rapports de dépannage et ses fichiers (thème La clé USB, juste en dessous).")
        , @('1 · Lancer l''outil', "Double-cliquer sur XPhare.cmd, sur la clé ou dans C:\Utilitaires. Une fenêtre noire apparaît une seconde puis disparaît : c'est le lanceur, l'outil s'ouvre ensuite. Les infos du poste et les badges « DÉJÀ INSTALLÉ » arrivent une seconde après la fenêtre.`nÀ l'écran : à gauche le poste et les dossiers, au centre les tuiles, en bas le journal.`nSi le badge « RELANCER EN ADMIN » apparaît en haut, cliquer dessus : une seule confirmation de Windows au lieu d'une par élément.`nPiège : avec des mises à jour du BIOS ou des pilotes, la clé USB peut décrocher. Le plus sûr : copier l'outil dans C:\Utilitaires et le lancer de là.")
        , @('2 · Regarder le poste et les alertes', "Le panneau Poste donne le modèle, Windows, la mémoire, BitLocker…`nUn bouton « ALERTE » en haut signale ce qui manque (antivirus de l'agence absent, logiciel attendu…) : survoler pour la liste.`nPiège : une alerte compte dans la santé du poste, la régler avant de rendre le PC.")
        , @('3 · Cocher ce qu''il faut', "Dossier de l'outil : les logiciels et scripts de la clé.`n« Logiciels Internet » : Chrome, Firefox, Microsoft 365… téléchargés chez l'éditeur.`n« Configuration Windows » : « Installer les mises à jour Windows », « Mises à jour du constructeur », « Gérer le menu Démarrer », réglages, nettoyage.`nAstuce : si un panier type a été enregistré, « DÉMARRAGE » le lance d'un clic (étapes 4 et 5 comprises).")
        , @('4 · Vérifier le panier', "Cliquer sur « Voir le panier » : la liste dans l'ordre d'exécution, à changer en glissant une ligne.`n« Valider les empreintes » enregistre les installateurs de la clé : un fichier modifié ensuite sera signalé.`nPiège : l'outil prévient si des favoris passent avant l'installation de Chrome.")
        , @('5 · Lancer et répondre aux questions', "Cliquer sur « LANCER ». Toutes les questions viennent maintenant : mises à jour facultatives, passages automatiques des mises à jour, édition de Microsoft 365, logiciels à désinstaller, menu Démarrer, barre des tâches…`nRépondre à tout : ensuite, plus rien ne sera demandé et le poste peut être laissé seul.")
        , @('6 · Suivre le panneau « En cours »', "Une carte par tâche : étape, temps écoulé, durée habituelle et reste estimé ; en tête, la fin estimée du panier. On peut continuer à naviguer dans l'outil.`nLe poste peut redémarrer seul (30 s) pour les mises à jour : se reconnecter avec le même compte, la reprise démarre seule au bout de 30 s. Outil lancé depuis la clé : la laisser branchée.`nPiège : une carte orange signale une tâche qui ne fait plus rien. Vérifier ses fenêtres ; « Arrêter » seulement si elle est vraiment bloquée.")
        , @('7 · Lire le bilan', "À la fin, le contrôle du poste s'ouvre avec le bilan en tête : ce qui est fait, chaque erreur avec sa raison et sa solution.`n« Relancer les erreurs » relance seulement ce qui a échoué. Sous le bilan, la santé du poste et chaque point à vérifier, avec sa solution ou un bouton qui la fait.`nObjectif : « Bon état » (85 / 100 ou plus) et plus aucun redémarrage en attente.")
        , @('8 · Remettre la fiche au client', "Cliquer sur « Fiche d'intervention » : la page s'ouvre dans le navigateur. Compléter « Client », « Intervenant », « N° de ticket » et les « Observations », puis « IMPRIMER / PDF ».`nPiège : ces champs ne sont pas enregistrés, imprimer avant de fermer la page.`nLa fiche pour Mes cours est déjà dans le dossier Fiches de la clé : elle est écrite toute seule à la fin du panier, avec le bilan et les conseils, même si l'outil a été lancé depuis C:\Utilitaires.`nPiège : sans clé branchée, elle attend sur le poste ; elle part sur la clé au prochain lancement de l'outil sur ce poste, clé branchée.")
        , @('9 · En cas de souci', "Cliquer sur « Rapport de dépannage » (en-tête du journal) : un .zip est déposé dans le dossier Depannage de la clé (sans clé branchée : à côté de l'outil, sur le poste). C'est lui qu'il faut envoyer pour faire analyser le problème. Les autres réponses sont dans les thèmes ci-dessous."))
    }
    @{ Title = 'Pour commencer'; Glyph = 'E768'; Items = @(
        , @('Lancer l''outil', "Double-cliquer sur XPhare.cmd, depuis la clé ou depuis C:\Utilitaires. En compte standard, le badge « Relancer en admin » relance l'outil avec les droits administrateur : une seule confirmation au lieu d'une par élément.")
        , @('Ce que l''outil propose', "Le dossier de l'outil est analysé : logiciels (.exe, .msi), pilotes (.inf), scripts (.ps1, .cmd, .bat), raccourcis (.url, .lnk) et favoris Chrome (.html). S'y ajoutent les « Logiciels Internet » (téléchargés chez l'éditeur au lancement) et la « Configuration Windows » (réglages, mises à jour, nettoyage).")
        , @('Cocher et lancer', "Cocher les tuiles voulues, puis « Voir le panier » : l'ordre est automatique (logiciels, pilotes, scripts, raccourcis, favoris, Windows) et se change en glissant une ligne. LANCER pose toutes les questions au début (Microsoft 365, mises à jour facultatives, logiciels à désinstaller…), puis tout tourne seul.")
        , @('Version de l''outil', "Le numéro (date du fichier) est affiché dans l'en-tête, le journal et la fiche. Si une copie plus récente existe sur le poste ou une clé, l'outil le signale et le bouton orange « Lancer la version plus récente » la relance avec le même panier coché.")
        , @('Apparence : taille et thème', "Bouton Apparence (en haut à droite, à côté de Réduire) : taille de l'interface de 80 % à 160 %, aussi avec Ctrl + molette, Ctrl +, Ctrl - et Ctrl 0 (taille normale). Au premier lancement, la taille suit l'écran (petit portable : plus petite ; grand écran 4K : plus grande) ; elle est gardée ensuite. Thème clair ou sombre : appliqué au prochain lancement de l'outil.")
        , @('Le journal', "En bas de la fenêtre. « Tout », « Alertes » (avertissements et erreurs) ou « Erreurs » seulement ; la zone de recherche ne garde que les lignes qui contiennent le texte tapé (nom d'un logiciel, d'une tâche). Le bouton à droite de la recherche agrandit le journal. Le fichier journal (C:\Temp\XPhare\Logs) garde toujours tout."))
    }
    @{ Title = 'La clé USB'; Glyph = 'E88E'; Items = @(
        , @('Ce qu''il faut y mettre', "Un dossier avec l'outil : XPhare.cmd (le lanceur, jamais proposé comme script), XPhare.ps1 (l'outil), et XPhare_Catalogue.csv. L'analyse des coupures Bureau à distance est intégrée (boutons des vues Poste et Serveur).`nL'outil analyse le dossier où il se trouve, sous-dossiers compris : ranger les installateurs, pilotes, scripts, raccourcis et favoris Chrome dans des sous-dossiers (Logiciels, Pilotes…), qui deviennent les dossiers de l'arborescence.`nDossiers « Préparation POSTE » : à la racine de la clé, à côté du dossier de l'outil, chaque dossier dont le nom commence par « Préparation POSTE » (Préparation POSTE DUPONT, Préparation POSTE MARTIN…) apparaît lui aussi dans l'arborescence, sous le dossier de l'outil, avec ses installateurs, pilotes, scripts et raccourcis en tuiles. Pratique pour les fichiers propres à un client. Outil lancé depuis C:\Utilitaires : ceux de la clé branchée sont proposés aussi. Le journal liste au lancement les dossiers ajoutés.")
        , @('Le catalogue (XPhare_Catalogue.csv)', "À ouvrir dans Excel ou le Bloc-notes, sans toucher au script. Une ligne par entrée : Internet (logiciel téléchargé par winget), Désinstaller (logiciel d'essai ou métier à retirer), Application (application du Store), Épingle (raccourci pour la barre des tâches), Alerte (logiciel qui doit être présent ou absent, service qui doit tourner), Réseau (serveur du client testé par le diagnostic). Il est créé au premier lancement s'il manque.")
        , @('Raccourcis sur le bureau du client', "Un raccourci vers un site (logiciel web du client) est un fichier .url : sur le bureau, clic droit › Nouveau › Raccourci, coller l'adresse, le nommer, puis copier le fichier obtenu dans un sous-dossier de l'outil (par client : Raccourcis DUPONT…). Un raccourci vers un dossier ou un serveur (\\serveur\partage) est un .lnk, copié tel quel.`nIcône : un fichier .ico du MÊME NOM à côté (VISION.url et VISION.ico), ou un seul .ico dans le dossier. L'outil la range sur le poste, elle ne dépend pas de la clé.`nChaque raccourci est une tuile : cochée, il est posé sur le bureau commun (tous les comptes) quand l'outil tourne en administrateur, sinon sur celui du compte.")
        , @('Ce que l''outil écrit sur la clé', "Dans le dossier de l'outil : Fiches (les fiches pour Mes cours), Depannage (les rapports .zip), RDS (les rapports des coupures Bureau à distance), XPhare_Durees.csv (durées habituelles, pour le reste estimé), XPhare_Demarrage.json et XPhare_Session.json (paniers DÉMARRAGE et SESSION enregistrés), XPhare_Empreintes.csv (installateurs validés), XPhare_Solutions.csv (corrections qui ont marché, de poste en poste).`nNe pas les supprimer : ils suivent l'outil de poste en poste.`nPiège : sur une clé en lecture seule, ils ne sont plus écrits. La fiche reste alors seulement sur le poste, dans C:\Temp\XPhare\Fiches.`nOutil lancé depuis C:\Utilitaires : fiches et rapports de dépannage vont quand même dans le dossier de l'outil sur la clé, si elle est branchée. Sinon, les fiches sont copiées sur la clé au prochain lancement de l'outil sur ce poste avec la clé.")
        , @('Au retour au bureau', "Brancher la clé et ouvrir Mes cours › Interventions : les fiches du dossier Fiches y sont proposées, à importer dans l'intervention du poste (une par une ou toutes) ; une fiche importée n'est plus reproposée. Sinon, bouton « Importer un inventaire… » de la liste des interventions : choisir le fichier, sur la clé ou ailleurs.`nEnvoyer les rapports du dossier Depannage s'il y en a, puis les supprimer de la clé.")
        , @('Mettre la clé à jour', "Copier le nouveau XPhare.ps1 sur la clé à la place de l'ancien (et XPhare_Catalogue.csv s'il a changé). Ne pas toucher aux fichiers que l'outil a écrits.`nClé préparée avec l'ancienne version de l'outil : copier XPhare.cmd et XPhare.ps1, puis supprimer les anciens fichiers de l'outil (dont XPhare_AnalyseRDS.ps1, désormais intégré) (le journal signale ceux qui restent). Catalogue, durées, solutions apprises, démarrage et fiches sont repris automatiquement sous leur nouveau nom au premier lancement.`nSur un poste où une copie plus ancienne tourne (C:\Utilitaires par exemple), l'outil signale la version de la clé et propose de la lancer avec le même panier.")
        , @('Santé de la clé', "À chaque lancement, l'outil vérifie sa clé sans rien y écrire : place libre, système de fichiers (FAT32 : aucun fichier de plus de 4 Go), lecture seule, état du disque, erreurs de lecture dans les journaux. Un problème s'affiche dans le journal et en message. Dans le diagnostic, le thème consacré à la clé USB de l'outil : la même vérification, plus la vitesse réelle et un contrôle d'intégrité (16 Mo écrits puis relus).`nPiège : une clé qui ne relit pas ce qu'elle a écrit, ou en lecture seule, est en fin de vie : en préparer une autre avant qu'elle lâche en plein panier.")
        , @('Message « Dossier source modifiable par tous les utilisateurs »', "N'importe quel compte du poste pourrait remplacer un installateur que l'outil lance ensuite en administrateur. Sur une clé, c'est normal (une clé n'a pas de droits d'accès) : garder la clé sur soi, et utiliser « Valider les empreintes » dans le panier, un installateur modifié est alors signalé avant d'être lancé. L'outil ne change pas les droits du dossier, c'est un simple avertissement."))
    }
    @{ Title = 'Pendant le panier'; Glyph = 'E916'; Items = @(
        , @('Ce qui tourne en même temps', "Les installations passent l'une après l'autre (Windows n'en accepte qu'une à la fois). Windows Update, les logiciels Internet, Microsoft 365 et les réglages avancent en parallèle. Menu Démarrer, barre des tâches, applications par défaut et favoris démarrent dès que les logiciels sont posés, sans attendre les mises à jour. Le nettoyage passe en dernier.")
        , @('Le panneau « En cours »', "Une carte par tâche, au-dessus du journal : temps écoulé, étape en cours, étapes faites (✓), en cours (●) et à venir (○), dernier détail (le survol montre les dernières lignes). Avec l'historique, « habituellement 12 min · reste environ 5 min », et en tête la fin estimée du panier. Il n'y a plus de fenêtre noire : le détail est gardé dans les journaux (Detail_*.txt).")
        , @('Tâche figée, bouton « Arrêter »', "Une carte passe en orange quand la tâche ne donne plus signe de vie (5 min sans activité, 15 min sans nouvelle étape pour Windows Update ou HP). « Arrêter » ferme de force la tâche et ce qu'elle a lancé : l'élément passe en erreur, relançable, et le panier continue. À réserver à une tâche vraiment bloquée.")
        , @('« Ne plus attendre »', "Apparaît quand l'outil attend la fin de programmes lancés par un installateur (installateur web, assistant resté ouvert). Il passe à la suite sans les fermer.")
        , @('Naviguer pendant le panier', "Les dossiers, le panier, le contrôle du poste et la recherche restent utilisables. Un seul panier à la fois sur le poste, toutes fenêtres XPhare confondues.")
        , @('Applications par défaut', "Windows interdit aux programmes de changer le navigateur, le lecteur PDF ou la messagerie d'un compte existant. L'outil le fait donc comme vous, dans Paramètres : en fin de panier, la page Applications par défaut s'ouvre et se règle seule (quelques secondes par type de fichier), puis le résultat est vérifié. Les nouveaux comptes sont réglés en plus, à leur première connexion.`nPiège : poste déverrouillé, et ne pas toucher la souris ni le clavier pendant ce réglage. L'outil lancé avec un autre compte administrateur ne peut pas régler le compte de la session.`nSi un réglage n'a pas pris, l'élément passe en erreur avec la marche à suivre ; « Réessayer » le refait.")
        , @('Lancer sur d''autres postes', "Bouton « Lancer sur d'autres postes » du panier : le même panier part sur d'autres PC du réseau du client, sans y aller. Il faut un compte administrateur de ces postes (partage C$ et tâches planifiées à distance, habituel avec un administrateur du domaine). Envoyé et lancé en compte Système : installateurs MSI (silencieux), scripts, pilotes, logiciels Internet et mises à jour Windows. Écarté, raison affichée : installateurs .exe qui posent des questions, Microsoft 365, réglages Windows et du compte, à faire avec l'outil sur le poste. Une fenêtre suit chaque poste (étape en cours, résultats) ; la fermer n'arrête rien, et le résultat de chaque poste est quand même noté dans le journal. Une étape bloquée plus de 2 heures (installateur qui attend une réponse) est arrêtée et notée en erreur. Aucun redémarrage n'est lancé : il est signalé.`nPiège : un script qui a besoin d'autres fichiers de son dossier ne les trouvera pas à distance (seul le script est envoyé)."))
    }
    @{ Title = 'Mises à jour'; Glyph = 'E895'; Items = @(
        , @('Windows Update', "Recherche, téléchargement puis installation, une mise à jour à la fois (le suivi dit laquelle, un échec n'arrête pas les autres). Question au lancement : OUI installe aussi les facultatives (préversions du mois), comme « Installer tout » dans Paramètres.")
        , @('Passages automatiques', "Quand des mises à jour ont été installées, l'outil redémarre seul (30 s) si besoin et relance les mises à jour à l'ouverture de session, 3 passages au plus. Le panier reprend là où il en était, sans reposer les questions.")
        , @('Mises à jour du constructeur (HP)', "HP Image Assistant est téléchargé chez HP à chaque fois (signature vérifiée, rien n'est stocké) : préparation, analyse du poste, puis téléchargement et installation des SoftPaq (BIOS, pilotes, micrologiciels). Les logiciels de l'application myHP ne sont pas traités. Un pilote « déjà installé et de nouveau proposé » est signalé : il ne tient pas, souvent remplacé par celui de Windows Update.")
        , @('Mettre à jour les logiciels installés', "winget (Chrome, 7-Zip, Adobe…) puis les applications du Microsoft Store. Le résultat dit combien de logiciels ont vraiment été mis à jour."))
    }
    @{ Title = 'Fin du panier'; Glyph = 'E9D5'; Items = @(
        , @('Le bilan', "Aucune fenêtre à valider : le contrôle du poste s'ouvre avec le bilan en tête : éléments terminés, chaque erreur avec sa raison et sa solution, mises à jour à refaire, redémarrage nécessaire. Le bouton « Relancer les erreurs » relance seulement ce qui a échoué ; « Réessayer » dans le panier relance un élément seul.")
        , @('Le contrôle du poste', "Santé du poste sur 100, puis chaque point (activation, antivirus, pilotes, mises à jour, disques, batterie, BitLocker…). Un point à vérifier affiche sa solution et, quand c'est possible, un bouton qui la fait : redémarrer, relancer la détection des périphériques, réessayer l'activation, mettre à jour les signatures, ouvrir BitLocker…")
        , @('La fiche d''intervention', "Bouton « Fiche d'intervention » du contrôle du poste : page à imprimer ou enregistrer en PDF, avec les travaux réalisés, les logiciels, le contrôle et une partie « Bilan et conseils » rédigée pour le client. Les deux fiches (client et Mes cours) sont écrites toutes seules à la fin de chaque panier ; la fiche pour Mes cours va dans le dossier Fiches de la clé (même outil lancé depuis C:\Utilitaires, clé branchée), une par poste et par jour (la plus récente remplace celle du matin). Le bouton les refait à jour, par exemple après un diagnostic.")
        , @('Historique et statistiques', "Entrée « Historique » de l'arborescence : toutes les interventions dont la fiche est sur la clé, sur une clé branchée ou sur ce poste (date, poste, modèle, domaine, santé rendue, opérations et erreurs, durée), avec une recherche (poste, numéro de série, domaine, logiciel…) et « Ouvrir » pour lire la fiche. En tête, les statistiques : interventions (total, 30 derniers jours, ce mois), temps de travail automatique, santé moyenne des postes rendus, erreurs les plus fréquentes, éléments les plus longs, interventions par domaine."))
    }
    @{ Title = 'Démarrage, session et reprise'; Glyph = 'E7E8'; Items = @(
        , @('DÉMARRAGE', "Le panier enregistré avec « Enregistrer comme démarrage » : un clic sur un poste neuf, toutes les questions au départ, puis installations, réglages et redémarrages enchaînés (5 tours au plus) jusqu'au contrôle du poste.")
        , @('SESSION', "Le panier enregistré avec « Enregistrer comme session » : les réglages du compte (raccourcis, favoris, barre des tâches…) pour un nouvel utilisateur d'un poste déjà préparé, sans redémarrage.")
        , @('Reprise après redémarrage', "Au lancement suivant, l'outil propose de reprendre (OUI automatique au bout de 30 s). Si la demande de droits administrateur est refusée ou expire (personne devant le poste), l'outil la redemande au lieu d'abandonner ; « Annuler » garde la reprise pour plus tard.`nOutil lancé depuis la clé : la laisser branchée pendant le redémarrage. Si elle change de lettre, l'outil retrouve la même clé tout seul (reconnue à son numéro de série : jamais une autre clé), sinon C:\Utilitaires ; sans clé, un message le dit à l'ouverture de session : la brancher puis lancer XPhare.cmd, la reprise est proposée."))
    }
    @{ Title = 'Diagnostic'; Glyph = 'E9D9'; Items = @(
        , @('Analyser un problème', "Choisir ce que dit le client (« Le PC est lent », « Le Wi-Fi décroche », « Outlook ou Office pose problème »…) : l'outil lance les analyses utiles. On peut aussi lancer un thème seul : stabilité, performance, réseau, bureautique, sécurité. Les résultats vont dans la fiche d'intervention.")
        , @('Corriger', "Chaque problème qui a une correction en un clic l'affiche à côté. « Corriger les points sûrs » applique d'un coup celles qui sont sans risque, avec une seule demande de droits administrateur, puis refait les analyses concernées.")
        , @('Surveillance du réseau', "Dans les thèmes Réseau, Wi-Fi et Bureau à distance : une mesure par seconde vers plusieurs cibles cochées ensemble (box, DNS, Internet, Microsoft 365, Teams, serveurs du client du catalogue) et vers d'autres saisies à la main : nom ou adresse IP (ping), ou nom:port (connexion, pour un site qui ne répond pas au ping, ex. srv-rds:3389).`nDurée : de 15 minutes à 24 heures, ou jusqu'à l'arrêt ; ARRÊTER à tout moment. La fenêtre ne bloque pas l'outil et le PC ne se met pas en veille.`nEn plus : débit de ce poste, débit total de la ligne lu sur la box quand elle le permet (UPnP), signal et borne Wi-Fi, appareils du réseau local (nom, type probable), test de débit en option.")
        , @('Rapport de la surveillance', "« OUVRIR LE RAPPORT » dans la fenêtre (à tout moment, avec les mesures faites jusque-là), ou « Ouvrir le rapport » dans le diagnostic une fois la surveillance finie : il ne s'ouvre jamais seul. Il donne la conclusion, chaque ralentissement avec sa cause probable et les appareils présents, les statistiques et courbes par cible, les coupures, les débits, le Wi-Fi et la liste des appareils.`nPiège : depuis un poste sur un switch, le trafic des autres appareils ne passe pas par lui. L'outil voit qu'un autre appareil sature la ligne, pas lequel : pour le nommer, regarder le débit par appareil dans l'interface de la box ou sur un switch administrable, aux heures indiquées.")
        , @('Coupures Bureau à distance', "Bouton « Coupures Bureau à distance » de la vue Poste : sur le poste d'un utilisateur qui se plaint de coupures RDS, analyse ses connexions Bureau à distance des 14 derniers jours et croise chaque coupure avec la veille, le Wi-Fi et la perte du réseau ou du VPN. Lecture seule, sans question ; le rapport HTML est dans C:\Temp\XPhare\RDS et copié dans le dossier RDS de l'outil sur la clé (sans clé branchée : à côté de l'outil).`nSur le serveur RDS : lancer XPhare sur le serveur, vue Serveur, bouton « Coupures Bureau à distance » : une fenêtre liste les comptes vus sur la période, choisir celui à analyser.")
        , @('Chronologie', "Thème « Chronologie » : les 14 derniers jours, jour par jour, avec ce qui a changé (logiciels installés ou retirés, mises à jour, pilotes) et les problèmes (écrans bleus, arrêts brutaux, plantages, pilote graphique, Wi-Fi, disque). En tête : ce qui a changé juste avant les premiers problèmes, le suspect n° 1 quand le client dit « ça marchait avant ». Lancé aussi par « Le PC est lent » et « Le PC plante ou redémarre seul ».")
        , @('Plantages et écrans bleus', "Thème Stabilité : chaque code d'écran bleu est expliqué (cause probable, piste) ; les minidumps partent dans le rapport de dépannage pour trouver le pilote exact (WinDbg). Les applications qui plantent sont données avec leur module fautif : un module tiers (complément, antivirus, pilote) désigne le vrai coupable. Aussi : pilote graphique qui décroche (écran noir quelques secondes), indice de fiabilité sur 30 jours avec le jour de la plus forte chute, résultat du « Test de la mémoire au redémarrage ».")
        , @('Lenteurs', "Thème Performance : temps perdu au démarrage par chaque programme, fréquence permise du processeur (bridé alors que le PC est branché : surchauffe ou chargeur), et bouton « Programmes au démarrage » pour en décocher : réversible, comme le Gestionnaire des tâches. Thème Matériel : veille et réveils (ce qui empêche la veille, réveils nocturnes et leur source), périphériques USB qui se reconnectent sans cesse, avec « Couper la veille USB ». Thème Espace disque : système de fichiers marqué à vérifier, et « Vérifier le disque » en lecture seule.")
        , @('Internet bloqué pour certains logiciels', "Thème Réseau : le proxy de Windows (Windows Update, winget, services) comparé à celui des navigateurs, avec « Aligner le proxy de Windows » ou le retour à l'accès direct, et les connexions HTTPS interceptées par un pare-feu ou un antivirus (cause des « certificat refusé »). Thème Sécurité : TLS 1.2 et anciens logiciels .NET, avec « Activer TLS 1.2 partout ».")
        , @('Outlook, Microsoft 365 et navigateurs', "Thème Bureautique : licence Microsoft 365 (reçue, activation partagée, ou mode réduit à venir), découverte automatique de la boîte mail (enregistrement DNS du domaine), serveur Exchange Online joignable, authentification moderne, « Nouveau profil Outlook » ; fichiers OneDrive en conflit (copie au nom du PC) ; taille et cache des navigateurs, avec « Vider le cache des navigateurs » (mots de passe et connexions gardés). Thème Session et compte : contrôleur de domaine, temps de réponse et dernière application des stratégies.")
        , @('Analyser un autre poste', "Bouton « Analyser un autre poste » (thèmes Stabilité et Réseau du client) : les analyses de stabilité, chronologie, performance, disque, mises à jour, matériel, réseau, impression et sécurité tournent sur un autre PC du réseau, en lecture seule, par la gestion à distance de Windows (WinRM, active sur un domaine en général). Il faut un compte administrateur de ce poste. Le rapport est enregistré dans les journaux et s'ouvre à la demande.")
        , @('Avant / après et solutions qui ont marché', "La fiche d'intervention compare la première analyse de la visite et la dernière : section « Avant / après l'intervention » avec chaque point amélioré (ou dégradé). Chaque correction lancée depuis le diagnostic est notée avec son effet dans XPhare_Solutions.csv, dans le dossier de l'outil : sur un autre poste, un point à régler indique combien de fois une correction l'a déjà réglé, et propose cette correction en premier. Les essais récents et ceux faits sur un poste semblable (même version de Windows, même modèle) comptent davantage. Pour mettre en commun l'expérience de plusieurs techniciens, déposer leurs fichiers à côté sous un autre nom (XPhare_Solutions_Paul.csv…) : ils sont lus ensemble.")
        , @('Décrire le problème', "En haut du diagnostic : taper ce que dit le client (« Outlook redemande le mot de passe », « l'imprimante de l'accueil ne sort rien ») ou un code d'erreur (0x80070643, -2147024891, erreur 1603), puis Entrée. L'outil propose les symptômes, thèmes et corrections les plus proches, explique le code (table de l'outil, sinon message de Windows) et peut chercher ce code sur le site de Microsoft (seul le code est envoyé).")
        , @('Quand une correction ne suffit pas', "Si le point est toujours là à l'analyse qui suit, la correction est notée « déjà essayée sans effet » et l'étape suivante est proposée à sa place (renouveler l'adresse IP, puis réinitialiser le réseau ; réinitialiser Windows Update, puis la Réparation système ; démarrer le service d'impression, puis vider la file, puis redémarrer…), sinon la correction la mieux notée par l'expérience.")
        , @('Annuler la dernière correction', "Avant une correction qui modifie le registre ou un fichier système (proxy, TLS, fichier hosts, Windows Update, Bureau à distance, carte réseau), les réglages touchés sont relevés dans ProgramData\XPhare-Admin\Annulations ; « Réinitialiser le réseau » et « Désactiver SMBv1 » créent un point de restauration (si la protection du système est active, un par 24 h au plus). Le bouton « Annuler : … » sous les thèmes remet les réglages d'avant, ou ouvre la Restauration du système.")
        , @('Contrôles propres au client', "Dans XPhare_Catalogue.csv, une ligne Contrôle ajoute une vérification au diagnostic, sans écrire de code : Service:nom, Registre:HKLM\chemin\Valeur=1, Événement:System/7031/7, Port:serveur:445, Fichier:chemin, Logiciel:Sage*. Colonne Thème (Impression, Réseau…) pour la ranger dans un thème, Correction pour proposer une correction de l'outil, Mots-clés pour la recherche. Le catalogue règle aussi le nom et la couleur affichés (lignes Marque).")
        , @('Exporter le diagnostic', "Bouton « Exporter le diagnostic (JSON) » : tous les résultats de la visite (thème, point, état, détail, correction, santé) dans C:\Temp\XPhare\Logs, et dans le dossier commun s'il est réglé, à joindre à un ticket ou à rassembler pour le parc.")
        , @('Santé avant / après', "Dès la première analyse, un cadre « Santé selon le diagnostic » donne une note sur 100, comparée à celle du début de l'intervention, avec les points réglés et ceux qui se sont dégradés. Repris dans le rapport pour le client.")
        , @('Rapport pour le client', "Bouton « Rapport pour le client » : page aux couleurs de la marque avec le problème signalé, la santé avant / après, ce qui a été fait, ce qui reste à surveiller et le détail des analyses. Dans le navigateur : Imprimer > Enregistrer au format PDF.")
        , @('Ça revient ? Tendances', "Chaque analyse est gardée sur le poste. Un point en défaut indique s'il l'était déjà aux visites précédentes (« en défaut depuis la visite du… », « revient »). Espace disque montre aussi l'évolution de la place libre et quand le disque sera plein à ce rythme. Le cadre « À surveiller » liste ce qui restait en défaut à la dernière visite, tant que le thème n'est pas relancé.")
        , @('Guides pas-à-pas', "Pour ce qui ne se corrige pas tout seul (imprimante réseau, nouveau profil Outlook, compte verrouillé, Wi-Fi) : bouton « Guides pas-à-pas » ou bouton « Guide : … » sous le thème. Cocher les étapes faites : le résultat va dans la fiche. Le catalogue peut en ajouter (lignes Guide).")
        , @('Corrections au prochain démarrage', "Bouton « Au prochain démarrage » : les corrections administrateur choisies sont lancées par Windows au redémarrage suivant, avant l'ouverture de session, puis la tâche se supprime. Le résultat apparaît dans le journal au lancement suivant de l'outil.")
        , @('Tester une règle', "Bouton « Tester une règle » : écrire une règle comme dans le catalogue (Service:Spooler, Port:srv:445…) pour voir comment l'outil la comprend et ce qu'elle donne sur ce poste. La ligne à coller dans le catalogue est copiée dans le presse-papiers.")
        , @('Parc de postes', "Bouton « Parc de postes » : choisir le dossier où sont rassemblés les diagnostics exportés (dossier commun par défaut). Une page classe les postes du plus fragile au plus sain et liste les problèmes les plus fréquents.")
        , @('Raccourcis clavier', "Ctrl+F : chercher (diagnostic ou dossier de l'outil). F5 : relancer la dernière analyse, ou rafraîchir la vue. Ctrl+Z dans le diagnostic : annuler la dernière correction. F1 : aide. Ctrl+molette : taille de l'interface.")
        , @('Codes d''erreur et de périphérique', "Dans « Décrire le problème », un code est expliqué avec la correction et le thème à analyser : Windows Update, Outlook (0x800CCC0E, 0x8004010F), Teams (caa70004), activation (0xC004F074), partages et session (erreur 53, 1219, 1326), impression (0x11B, 0x709). « Code 43 » dans une phrase qui parle d'un périphérique (« la webcam USB affiche code 43 ») donne le sens du Gestionnaire de périphériques.")
        , @('Aperçu avant correction', "Clic droit sur un bouton de correction (ligne du diagnostic ou résultat de recherche) : ce que fait la correction, si elle demande les droits administrateur, ce qui est sauvegardé avant (registre, fichiers, point de restauration), si elle s'annule, si un redémarrage suit, et les commandes lancées. Puis « Oui » pour l'appliquer.")
        , @('Scénarios de réparation', "Bouton « Scénarios de réparation » : plusieurs corrections dans l'ordre (réseau complet, Windows Update en profondeur, impression bloquée, Microsoft 365 et Teams, son, caméra et micro). Les étapes sont proposées, à décocher au besoin ; chaque correction garde ses questions et sa sauvegarde ; arrêt au premier échec ou refus, puis le thème est analysé de nouveau.")
        , @('Photo du système avant / après', "Bouton « Photo du système » avant de corriger : services, programmes au démarrage, pilotes, logiciels, tâches planifiées, proxy, DNS et fichier hosts (dossier Logs\Photos, 10 dernières gardées). Puis « Comparer à la photo » : ce qui a été ajouté, retiré ou modifié, dans le journal et dans le rapport pour le client. Utile aussi d'une visite à l'autre : « qu'est-ce qui a changé depuis la dernière fois ? ».")
        , @('Ticket et durée', "Bouton « N° de ticket » : le numéro est repris dans le rapport, l'export JSON et le mail, avec l'heure de début et la durée de l'intervention (depuis l'ouverture de l'outil).")
        , @('Fin d''intervention', "Bouton « Fin d'intervention » : n° de ticket si besoin, vérifications à cocher avec le client (impressions, messagerie, partages, sauvegarde, mises à jour…), rapport pour le client avec ces vérifications, puis mail. Liste à adapter dans le catalogue : Fin;texte;;Oui (cochée d'avance), Non, ou Masquer (retirer une vérification par défaut).")
        , @('Rapport par mail', "Bouton « Envoyer le rapport par mail » : brouillon Outlook avec le rapport en pièce jointe, objet et texte préremplis (poste, ticket, santé avant / après, nombre d'actions et de points à surveiller). Vous ajoutez le destinataire, relisez et envoyez vous-même. Sans Outlook : messagerie par défaut et rapport sélectionné dans l'Explorateur, à glisser dans le mail.")
        , @('Inventaire du poste', "Bouton « Inventaire du poste » : fabricant, modèle, n° de série et lien vers la garantie (Dell, Lenovo, HP), BIOS, processeur, mémoire, disques, carte graphique, réseau, Windows, logiciels installés et, si demandé, mises à jour disponibles (winget, jusqu'à une minute et demie). Page imprimable et CSV dans C:\Temp\XPhare\Logs, et dans le dossier commun (Inventaires) s'il est réglé.")
        , @('Corriger un autre poste', "Après « Analyser un autre poste », les corrections qui se lancent sans l'utilisateur (administrateur, rien dans son compte) sont proposées pour ce poste-là, rien de coché d'avance, avec confirmation. Lancées par WinRM avec votre compte ; les réglages sont sauvegardés sur l'autre poste avant ; résultat dans le journal et la fiche.")
        , @('Pourquoi ce score', "Chaque point à vérifier retire 4 points de pénalité, chaque erreur 12 ; le score vaut 100 × e^(−pénalités / 100) : une erreur donne 89, mais un poste très chargé ne tombe jamais à 0 et chaque point réglé fait remonter le score. Sous la jauge, les plus grosses pertes en clair ; au survol de la jauge (ou du score du diagnostic), le détail complet. Un point du catalogue au niveau « Info » est affiché mais ne compte pas.")
        , @('Antivirus', "N'importe quel antivirus actif et à jour suffit (Defender, Sophos, ESET, Bitdefender…). Quand un autre antivirus protège le poste, Microsoft Defender se met en pause : c'est normal et ce n'est pas compté comme un problème. Pour exiger un antivirus précis chez un client : Réglage;Antivirus;Sophos* dans son catalogue.")
        , @('Comptes locaux et pilotes anciens', "Le contrôle du poste signale le compte Invité activé (erreur), les comptes sans mot de passe obligatoire et les administrateurs autres que l'utilisateur (à faire confirmer par le client), ainsi que les pilotes graphique, réseau et son de plus de 5 ans (« Mises à jour du constructeur »).")
        , @('Page pour le client', "Bouton « Page pour le client » (contrôle du poste ou diagnostic) : une page simple, sans jargon, à montrer ou imprimer pour l'utilisateur : état de son ordinateur en une phrase, ce qui a été fait, ce qu'il reste à prévoir, conseils adaptés. Le rapport de diagnostic reste le document technique.")
        , @('Un bouton pour chaque problème', "Chaque point à vérifier ou en erreur a son bouton : la correction précise quand la cause est connue (service, logiciel, pilote…), sinon « Réparer automatiquement » : les corrections sûres du thème dans l'ordre (pilotes, réparation système, disque…), avec une seule question au début ; l'outil s'arrête dès que le problème a disparu. Rien n'est envoyé sur Internet.")
        , @('Journaux et fiabilité', "Thème « Journaux et fiabilité » : erreurs des journaux Système et Application des 7 derniers jours, regroupées. Chaque erreur connue a son bouton : démarrer le service ou le passer en démarrage différé, réparer le logiciel en cause, installer les pilotes, Visual C++, réappliquer les stratégies, reconstruire l'index… Les erreurs inconnues répétées ont « Réparer automatiquement ». Plus les plantages de logiciels et les installations échouées des 30 derniers jours.")
        , @('Logiciel qui plante', "Une ligne par logiciel qui a planté 3 fois ou plus, avec le module fautif. Bouton « Réparer le logiciel » : mise à jour par winget ou réparation Windows Installer, du programme ou du logiciel auquel appartient le module fautif (complément, utilitaire du constructeur…). S'il plante encore après, le bouton devient « Désinstaller le logiciel » (avec confirmation) ; sans nouveau plantage, la ligne repasse en OK.")
        , @('Test de la mémoire', "Proposé seulement si le PC a fait un écran bleu ou un arrêt brutal. Bouton « Planifier le test de la mémoire » : le test se lance au prochain démarrage (15 à 30 minutes) ; l'outil propose de redémarrer tout de suite. Le résultat s'affiche dans le thème Stabilité au lancement suivant ; en cas d'erreurs, remplacer la barrette (action matérielle).")
        , @('Second avis antivirus', "Thème Sécurité. « Second avis Microsoft » : télécharge Microsoft Safety Scanner (signature de Microsoft vérifiée), analyse le poste et supprime ce qu'il trouve (10 à 30 minutes). « Analyse hors ligne » : le PC redémarre aussitôt dans l'analyse Microsoft Defender hors ligne (15 minutes) pour retirer ce qui se cache quand Windows tourne ; résultat dans Sécurité Windows › Historique de protection. Après l'analyse rapide, la réparation automatique enchaîne ces deux étapes.")
        , @('Confidentialité', "Configuration Windows › Confidentialité, ou bouton « Confidentialité » du thème Sécurité : télémétrie au minimum, pas d'identifiant de publicité, d'historique d'activités ni d'envoi de la saisie, pas de contenu suggéré ; en option Copilot et Recall, presse-papiers synchronisé, localisation. Stratégies pour tous les comptes, reprises de WinUtil. Annulables : Diagnostic › Annuler la dernière correction.")
        , @('Sauvegarder les données', "Configuration Windows › Poste, ou bouton du thème Windows et sauvegarde. Copie les données du compte de la session vers un disque externe, une clé ou un partage (jamais le même disque) : dossiers personnels, favoris des navigateurs, Outlook (signatures, PST), listes des logiciels, imprimantes et lecteurs réseau, Wi-Fi en option (mots de passe en clair). Les fichiers OneDrive seulement en ligne ne sont pas copiés : ils sont déjà dans le cloud. La place libre est vérifiée avant ; le résumé est dans Sauvegarde.txt.")
        , @('Réparations profondes', "Thème Windows et sauvegarde. « Réparer WMI » : vérifie le dépôt WMI, le récupère, le réinitialise en dernier recours (inventaires et logiciels qui ne lisent plus le système). « Réparer les droits du profil » : remet le propriétaire et les droits hérités sur les fichiers du compte de la session (« Accès refusé » dans ses propres dossiers), après un point de restauration.")
        , @('Récupérer des fichiers effacés', "Thème Espace disque › « Récupérer des fichiers effacés » : Windows File Recovery de Microsoft (installé au besoin). Choisir les types de fichiers, le lecteur, puis un dossier sur un AUTRE lecteur (clé USB). Ne plus rien enregistrer sur le disque concerné avant. Recherche approfondie : fichiers effacés depuis longtemps, disque formaté, clé ou carte mémoire.")
        , @('Garantie et diagnostic matériel', "Thème Matériel. « Garantie du constructeur » : date de fin lue sur le poste quand l'outil du constructeur l'a enregistrée (Dell Command | Monitor, affichée aussi dans le thème), sinon page de garantie du constructeur avec le n° de série copié. « Diagnostic matériel au démarrage » : touche à utiliser (Dell F12, HP Échap puis F2, Lenovo F10) et redémarrage pour lancer les tests du constructeur.")
        , @('Windows et sauvegarde', "Thème « Windows et sauvegarde » : sauvegarde des documents (OneDrive, Historique des fichiers ou logiciel de sauvegarde), points de restauration, Recherche Windows, Bluetooth, applications du Store, certificats personnels qui expirent et fichiers système abîmés. Sans sauvegarde : en parler au client avant toute réparation lourde.")
        , @('Partager une solution trouvée à la main', "En fin d'intervention, si vous avez réglé le problème sans l'outil, notez les étapes (séparées par |). Elles deviennent un « Guide proposé par un technicien », retrouvé tout de suite par la recherche, dans XPhare_Guides_proposes.csv (clé et dossier commun), et proposé dans les règles suggérées de l'éditeur du catalogue pour être validé."))
    }
    @{ Title = 'Catalogue avancé et sécurité'; Glyph = 'E72E'; Items = @(
        , @('Catalogue d''un client', "Un fichier XPhare_Catalogue_<Nom>.csv à côté du catalogue est lu en plus quand <Nom> est le domaine du poste (court ou complet) ou le début de son nom : contrôles, alertes, serveurs, guides propres à ce client.")
        , @('Condition « Si »', "Dernière colonne du catalogue : la ligne ne vaut que sur les postes concernés. Domaine:dupont*, Poste:COMPTA*, Logiciel:Sage*, avec ! devant pour « sauf », plusieurs séparées par & .")
        , @('Parc : évolution et clients', "Le tableau du parc compare le dernier diagnostic de chaque poste au précédent : colonne Évolution, liste des postes dont la santé a baissé de 5 points ou plus, et moyenne par client (domaine du poste). La colonne « Solution dans l'outil » et la liste « À améliorer en priorité dans l'outil » montrent les problèmes fréquents sans correction en un clic : à ajouter au catalogue en premier.")
        , @('Dossier commun aux techniciens', "Ligne Réglage;Partage;\\serveur\dossier : l'expérience des corrections (qui a marché où) y est partagée, les diagnostics exportés et les rapports y sont copiés. Sans cette ligne, tout reste sur la clé.")
        , @('Mode audit', "Lancer XPhare avec -Audit, ou ligne Réglage;Audit;Oui : lecture seule. Analyses, recherche et rapports restent possibles ; corrections, annulations, planifications et paniers sont refusés. « MODE AUDIT » s'affiche à côté de la version.")
        , @('Version validée', "Menu Apparence (pinceau) > « Valider cette version de l'outil » : les empreintes de XPhare.ps1 et des catalogues sont gardées dans un dossier réservé aux administrateurs. Au lancement suivant, toute modification est signalée dans le journal.")
        , @('Test automatique', "XPhare.cmd -Test ouvre l'outil hors de l'écran, passe par chaque vue et les fonctions du diagnostic sans rien corriger, puis se ferme. Résultat dans C:\Temp\XPhare\Logs\AutoTest_*.txt (code de sortie 0 si tout est passé).")
        , @('Éditeur du catalogue', "Bouton « Modifier le catalogue » (diagnostic) ou menu Apparence : le catalogue en tableau. « Vérifier » contrôle chaque ligne avec les mêmes règles que la lecture (type, contrôle, correction connue, condition Si…). Les commentaires (#) restent à leur place, une copie .bak est faite avant d'enregistrer ; effet au prochain lancement.")
        , @('Règles suggérées', "Dans l'éditeur du catalogue : « Règles suggérées par l'expérience » propose les corrections qui ont réglé un même point au moins 3 fois sur 2 postes ou plus (60 % de réussite au moins), d'après l'expérience de ce dossier et du dossier commun. Elles s'ajoutent comme guides, retrouvés par la recherche avec les mots du point.")
        , @('Mise à jour depuis le dossier commun', "Menu Apparence > « Publier cette version dans le dossier commun » copie XPhare.ps1 dans <dossier commun>\Outil. Au lancement, les autres techniciens se voient proposer la mise à jour si cette copie est plus récente : elle est vérifiée (encodage, syntaxe), l'ancienne version est gardée en .bak, puis l'outil se relance avec le panier coché. Valider ensuite la nouvelle version si l'intégrité est utilisée.")
        , @('Sources en modules', "Pour faire évoluer l'outil : modifier les fichiers du dossier src (un par partie, numérotés dans l'ordre), puis lancer src\Construire.cmd, qui vérifie la syntaxe et recrée XPhare.ps1, le seul fichier à distribuer. Les dossiers src, Tests et les sauvegardes (marqués .xphare-dev) ne sont jamais proposés à l'installation."))
    }
    @{ Title = 'En cas de problème'; Glyph = 'E7BA'; Items = @(
        , @('Rapport de dépannage', "Bouton dans l'en-tête du journal : un seul .zip avec les journaux et transcriptions des 2 derniers jours, le détail des tâches, les rapports HP et l'état du poste. Il est déposé dans le dossier Depannage de la clé, même outil lancé depuis C:\Utilitaires (sans clé branchée : dossier Depannage à côté de l'outil, sur le poste) : c'est lui qu'il faut envoyer pour faire analyser un problème.")
        , @('Où sont les journaux', "C:\Temp\XPhare\Logs : Utilitaires_*.log (journal), Session_*.txt (transcription), Detail_*.txt (ce que faisait chaque tâche), HP_* (rapports HP), Reseau_*.html et Reseau_*.csv (surveillance du réseau : rapport et mesures brutes). Ils sont gardés 30 jours ; les fiches ne sont jamais supprimées.")
        , @('Windows Update dit « à jour » mais Paramètres en affiche', "Ce sont souvent des mises à jour facultatives (préversion du mois) : relancer « Installer les mises à jour Windows » et répondre OUI à la question des facultatives. La page Paramètres est rafraîchie à la fin.")
        , @('Clé USB débranchée en plein panier', "Le message le dit (« La clé USB ne répond plus »). Le plus sûr : copier l'outil sur C:\Utilitaires et le lancer de là, surtout avec des mises à jour du BIOS ou des pilotes USB. Lancé de là, la fiche pour Mes cours arrive quand même sur la clé : à la fin du panier si elle est rebranchée, sinon au prochain lancement de l'outil sur ce poste, clé branchée.")
        , @('winget : certificat refusé (0x8A15005E)', "Un pare-feu ou un proxy inspecte les connexions, ou winget est trop ancien : mettre à jour « Programme d'installation d'application » depuis le Microsoft Store, ou essayer sur un autre réseau. Chrome et Firefox se rabattent seuls sur un téléchargement direct.")
        , @('L''outil ne démarre pas : fichier bloqué', "Outil reçu par mail, Teams ou téléchargé : Windows le marque « venu d'Internet » et refuse de le lancer. Le lanceur le dit dans sa fenêtre noire. Pour le débloquer : clic droit sur XPhare.ps1 › Propriétés › cocher « Débloquer » › OK, puis relancer XPhare.cmd.`nInstallateurs et scripts du panier marqués de la même façon : débloqués tout seuls au lancement, une fois signés, validés ou acceptés, pour que l'avertissement de Windows ne bloque pas le panier ; le journal les liste.")
        , @('L''outil met du temps à s''ouvrir', "D'habitude, la fenêtre s'ouvre en 2 à 3 secondes ; les infos du poste, les badges « DÉJÀ INSTALLÉ » et les alertes arrivent une seconde après (« lecture du poste… » en attendant).`nPremière ouverture d'une nouvelle version sur un poste : l'antivirus (Windows Defender ou un autre) examine l'outil, parfois une dizaine de secondes de plus. Il ne le fait qu'une fois par version : les ouvertures suivantes sont rapides. Ce n'est pas une raison pour ajouter une exclusion dans l'antivirus du client.`nLent à chaque fois : outil lancé depuis une clé lente ou un partage réseau. Le copier dans C:\Utilitaires ; le thème « Clé USB de l'outil » du diagnostic mesure la vitesse de la clé."))
    }
)

#region Historique et statistiques
# Historique des interventions : fiches pour Mes cours du dossier de l'outil (clé), des clés branchées et de ce poste,
# une par poste et par jour. Chacune donne le poste, le relevé, la santé, la durée, les travaux et le bilan.
function Read-FicheFile([string]$Path) {
    $f = [ordered]@{ File = $Path; Pc = ''; Serial = ''; Model = ''; Windows = ''; Domain = ''; User = ''; Date = $null; Health = $null; Seconds = 0; Works = @(); Bilan = @() }
    $section = ''
    foreach ($l in [IO.File]::ReadAllLines($Path, [Text.Encoding]::UTF8)) {
        if ($l -match '^\[(.+)\]\s*$') { $section = $Matches[1]; continue }
        if (-not $l.Trim() -or $l.StartsWith('#')) { continue }
        switch ($section) {
            '' {
                if ($l -match '^([^:]+?)\s*:\s*(.*)$') {
                    $v = $Matches[2].Trim()
                    switch ($Matches[1]) { 'Nom du poste' { $f.Pc = $v } 'Numéro de série' { $f.Serial = $v } 'Modèle' { $f.Model = $v } 'Windows' { $f.Windows = $v }
                                           'Domaine' { $f.Domain = $v } 'Utilisateur connecté' { $f.User = $v }
                                           'Date du relevé' { $f.Date = try { [datetime]::ParseExact($v, 'yyyy-MM-dd HH:mm:ss', $null) } catch { $null } } }
                }
            }
            # Section de la fiche ; fiches plus anciennes : section au nom de l'ancien outil (module 019).
            { $_ -in 'XPhare', $LegacyName } {
                if ($l -match '^Santé\s*:\s*(\d+)') { $f.Health = [int]$Matches[1] }
                elseif ($l -match '^Durée\s*:\s*(\d+)') { $f.Seconds = [int]$Matches[1] }
            }
            'Travaux' { $p = $l -split '\s*\|\s*', 6; if ($p.Count -ge 5) { $f.Works += [pscustomobject]@{ State = $p[2]; Type = $p[3]; Name = $p[4]; Result = $(if ($p.Count -ge 6) { $p[5] }) } } }
            'Bilan' { $p = $l -split '\s*\|\s*', 3; if ($p.Count -ge 3) { $f.Bilan += [pscustomobject]@{ Tone = $p[0]; Title = $p[1]; Text = $p[2] } } }
        }
    }
    if (-not $f.Date) { $f.Date = (Get-Item -LiteralPath $Path).LastWriteTime }
    [pscustomobject]$f
}
function Get-InterventionHistory {
    $dirs = @(@($FicheKeyDir, $SheetDir) + @(Get-KeyFicheDirs)) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique
    $seen = @{}
    $out = foreach ($d in $dirs) {
        foreach ($file in @('XPhare', $LegacyName | ForEach-Object { Get-ChildItem -LiteralPath $d -Filter "*-$_-*.txt" -File -ErrorAction SilentlyContinue })) {
            if ($seen.ContainsKey($file.Name)) { continue }
            $seen[$file.Name] = 1
            # Fichier qui n'est pas une fiche (abîmé, copié à la main) : sans nom de poste, il n'est pas compté.
            try { $r = Read-FicheFile $file.FullName; if ($r.Pc) { $r } } catch { }
        }
    }
    @($out | Sort-Object Date -Descending)
}
# Statistiques : interventions, temps de travail automatique, santé rendue, erreurs fréquentes, éléments les plus longs.
function Get-InterventionStats($History) {
    $h = @($History)
    $since30 = (Get-Date).AddDays(-30)
    $month = Get-Date -Day 1 -Hour 0 -Minute 0 -Second 0
    $errs = @($h | ForEach-Object { $_.Works } | Where-Object { $_.State -eq 'Erreur' } | Group-Object Name | Sort-Object Count -Descending | Select-Object -First 6)
    $healths = @($h | Where-Object { $null -ne $_.Health } | ForEach-Object Health)
    $secs = @($h | Where-Object { $_.Seconds -gt 0 } | ForEach-Object Seconds)
    # Éléments les plus longs : médiane des durées enregistrées (XPhare_Durees.csv), nom repris de la clé de l'élément.
    $long = @(foreach ($e in (Get-DurationStats).GetEnumerator()) { [pscustomobject]@{ Name = (($e.Key -split '\|')[-1] -split '\\')[-1] -replace '\.(exe|msi|ps1|cmd|bat)$', ''; Sec = $e.Value } }) | Sort-Object Sec -Descending | Select-Object -First 6
    [pscustomobject]@{
        Count = $h.Count; Pcs = @($h | ForEach-Object { $_.Serial + $_.Pc } | Sort-Object -Unique).Count
        Last30 = @($h | Where-Object { $_.Date -ge $since30 }).Count; ThisMonth = @($h | Where-Object { $_.Date -ge $month }).Count
        Busy = ($secs | Measure-Object -Sum).Sum; BusyAvg = $(if ($secs.Count) { ($secs | Measure-Object -Average).Average } else { 0 })
        Works = @($h | ForEach-Object { $_.Works }).Count; WorkErr = @($h | ForEach-Object { $_.Works } | Where-Object { $_.State -eq 'Erreur' }).Count
        Health = $(if ($healths.Count) { ($healths | Measure-Object -Average).Average } else { $null })
        Errors = $errs; Longest = $long
        Domains = @($h | Where-Object { $_.Domain } | Group-Object Domain | Sort-Object Count -Descending | Select-Object -First 5)
    }
}

function Show-History {
    $script:View = 'History'
    $FolderTools.Visibility = 'Collapsed'
    $Breadcrumb.Text = 'HISTORIQUE'
    $TitleMain.Text = 'Historique, '
    $TitleSub.Text = 'interventions et statistiques.'
    $Subtitle.Text = 'Fiches de la clé, des clés branchées et de ce poste · une par poste et par jour.'
    $ContentPanel.Children.Clear()
    Start-TitleTransition
    $script:History = @(Get-InterventionHistory)
    $st = Get-InterventionStats $script:History  # controle-ok : objet avec sa propre valeur Count
    $card = {
        param([string]$Title, [string]$Body)
        $c = New-Xaml @"
<Border XMLNS Margin="0,0,12,8" Padding="16,11" CornerRadius="8" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <StackPanel><TextBlock Name="T" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6"/><TextBlock Name="B" FontSize="12.5" Foreground="#B4B4BC" Margin="0,5,0,0" TextWrapping="Wrap" LineHeight="18"/></StackPanel>
</Border>
"@
        $c.FindName('T').Text = $Title; $c.FindName('B').Text = $Body
        $c
    }
    Add-AnimatedContent (New-SectionHeader '01' 'Statistiques' 'E9D2')
    if (-not $st.Count) { Add-AnimatedContent (& $card 'Aucune fiche pour l''instant' 'Chaque panier écrit une fiche pour Mes cours (dossier Fiches de la clé) : elles apparaîtront ici, avec les statistiques.') }
    else {
        Add-AnimatedContent (& $card 'Interventions' ('{0} fiche(s) · {1} poste(s) différent(s) · {2} ces 30 derniers jours · {3} ce mois-ci' -f $st.Count, $st.Pcs, $st.Last30, $st.ThisMonth))
        Add-AnimatedContent (& $card 'Temps de travail automatique' ('{0} au total · {1} en moyenne par intervention · {2} opération(s) menée(s) par l''outil, dont {3} en erreur ({4:P0})' -f (Format-Duration $st.Busy), (Format-Duration $st.BusyAvg), $st.Works, $st.WorkErr, $(if ($st.Works) { $st.WorkErr / $st.Works } else { 0 })))
        if ($null -ne $st.Health) { Add-AnimatedContent (& $card 'Santé des postes rendus' ('{0:N0} / 100 en moyenne' -f $st.Health)) }
        if ($st.Errors.Count) { Add-AnimatedContent (& $card 'Erreurs les plus fréquentes' (($st.Errors | ForEach-Object { "$($_.Name) × $($_.Count)" }) -join ' · ')) }
        if (@($st.Longest).Count) { Add-AnimatedContent (& $card 'Éléments les plus longs (durée habituelle)' ((@($st.Longest) | ForEach-Object { '{0} {1}' -f $_.Name, (Format-Duration $_.Sec) }) -join ' · ')) }
        if ($st.Domains.Count) { Add-AnimatedContent (& $card 'Par domaine (client)' (($st.Domains | ForEach-Object { "$($_.Name) × $($_.Count)" }) -join ' · ')) }
    }
    Add-AnimatedContent (New-SectionHeader '02' "Interventions · $($script:History.Count)" 'E81C')
    $bar = New-Xaml @"
<Grid XMLNS Margin="0,0,12,10" Width="420" HorizontalAlignment="Left">
  <TextBox Name="Q" Background="#0A0A0C" Foreground="#F4F4F6" BorderBrush="#24242A" FontSize="12" Padding="8,5" CaretBrush="#F4F4F6"/>
  <TextBlock Name="H" Text="Rechercher : poste, modèle, numéro de série, domaine, logiciel…" FontSize="12" Foreground="#5C5C66" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
</Grid>
"@
    $list = New-Object Windows.Controls.StackPanel
    $script:HistoryList = $list
    $q = $bar.FindName('Q'); $hint = $bar.FindName('H')
    $q.Add_TextChanged({ param($s) $hint.Visibility = if ($s.Text) { 'Collapsed' } else { 'Visible' }; Update-HistoryList $s.Text.Trim() }.GetNewClosure())
    Add-AnimatedContent $bar
    [void]$ContentPanel.Children.Add($list)
    Update-HistoryList ''
    $ContentScroll.ScrollToTop()
}
function Update-HistoryList([string]$Query) {
    $list = $script:HistoryList
    if (-not $list) { return }
    $list.Children.Clear()
    $rows = @($script:History | Where-Object {
        # Recherche aussi dans le résultat des opérations et le bilan (« qu'a-t-on fait pour l'imprimante la dernière fois ? »).
        -not $Query -or (@($_.Pc, $_.Serial, $_.Model, $_.Domain, $_.User, $_.Windows) + @($_.Works | ForEach-Object { $_.Name; $_.Result }) + @($_.Bilan | ForEach-Object { $_.Title; $_.Text }) |
            Where-Object { $_ -and "$_".IndexOf($Query, [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count })
    foreach ($f in $rows | Select-Object -First 150) {
        $err = @($f.Works | Where-Object State -eq 'Erreur').Count
        $tone = if ($err) { '#FF6A60' } elseif ($null -ne $f.Health -and $f.Health -lt 60) { '#E3A008' } else { '#3FB950' }
        $c = New-Xaml @"
<Border XMLNS Margin="0,0,12,6" Padding="14,9" CornerRadius="8" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <StackPanel>
      <StackPanel Orientation="Horizontal"><TextBlock Text="■" FontSize="9" Foreground="$tone" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Name="T" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6"/></StackPanel>
      <TextBlock Name="B" FontSize="12" Foreground="#9A9AA3" Margin="17,3,0,0" TextWrapping="Wrap"/>
    </StackPanel>
    <Button Name="O" Grid.Column="1" Style="{DynamicResource XGhost}" Padding="10,4" FontSize="10" VerticalAlignment="Center" ToolTip="Ouvrir la fiche (texte) dans le Bloc-notes"><TextBlock Text="Ouvrir"/></Button>
  </Grid>
</Border>
"@
        $c.FindName('T').Text = '{0:dd/MM/yyyy HH:mm} · {1} · {2}' -f $f.Date, $f.Pc, $f.Model
        $c.FindName('B').Text = (@($(if ($f.Domain) { $f.Domain }), $f.Windows, $(if ($null -ne $f.Health) { "santé $($f.Health) / 100" }),
            ('{0} opération(s){1}' -f $f.Works.Count, $(if ($err) { " dont $err en erreur : $((@($f.Works | Where-Object State -eq 'Erreur' | ForEach-Object Name)) -join ', ')" })),
            $(if ($f.Seconds) { Format-Duration $f.Seconds })) | Where-Object { $_ }) -join ' · '
        $c.FindName('O').Tag = $f.File
        $c.FindName('O').Add_Click({ param($s) if (-not $script:TroubleQuiet) { Start-Process notepad.exe "`"$($s.Tag)`"" } })
        [void]$list.Children.Add($c)
    }
    if (-not $rows.Count) { $t = New-Object Windows.Controls.TextBlock; $t.Text = 'Aucune intervention ne correspond.'; $t.Foreground = Get-Brush '#9A9AA3'; $t.Margin = '0,4,0,0'; [void]$list.Children.Add($t) }
    elseif ($rows.Count -gt 150) { $t = New-Object Windows.Controls.TextBlock; $t.Text = "… et $($rows.Count - 150) autre(s) : préciser la recherche."; $t.Foreground = Get-Brush '#9A9AA3'; [void]$list.Children.Add($t) }
}
#endregion

function Show-Help {
    $script:View = 'Help'
    $FolderTools.Visibility = 'Collapsed'
    $Breadcrumb.Text = 'AIDE'
    $TitleMain.Text = 'Aide, '
    $TitleSub.Text = 'guide de l''outil.'
    $Subtitle.Text = 'Fonctionnement et problèmes courants · touche F1 partout.'
    $ContentPanel.Children.Clear()
    Start-TitleTransition
    $bar = New-Xaml @"
<StackPanel XMLNS Orientation="Horizontal" Margin="0,0,0,4">
  <Button Name="Print" Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" ToolTip="Ouvre l'aide dans le navigateur, à imprimer ou à enregistrer en PDF pour la partager">
    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE749;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Page imprimable" VerticalAlignment="Center"/></StackPanel>
  </Button>
</StackPanel>
"@
    $bar.FindName('Print').Add_Click({ Open-HelpPage })
    Add-AnimatedContent $bar
    $n = 0
    foreach ($t in $HelpTopics) {
        $n++
        Add-AnimatedContent (New-SectionHeader ('{0:00}' -f $n) $t.Title $t.Glyph)
        foreach ($i in $t.Items) {
            $card = New-Xaml @"
<Border XMLNS Margin="0,0,12,8" Padding="16,11" CornerRadius="8" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <StackPanel>
    <TextBlock Name="T" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6"/>
    <TextBlock Name="B" FontSize="12.5" Foreground="#B4B4BC" Margin="0,5,0,0" TextWrapping="Wrap" LineHeight="18"/>
  </StackPanel>
</Border>
"@
            $card.FindName('T').Text = $i[0]
            # Une ligne par phrase ; « Piège » et « Astuce » ressortent (orange, vert).
            $body = $card.FindName('B')
            $first = $true
            foreach ($line in "$($i[1])" -split "`n") {
                if (-not $first) { $body.Inlines.Add((New-Object Windows.Documents.LineBreak)) }
                $first = $false
                if ($line -match '^(Piège|Astuce|À l''écran|Objectif)\s*:\s*(.*)$') {
                    $h = New-Object Windows.Documents.Run "$($Matches[1]) : "
                    $h.FontWeight = 'Bold'
                    $h.Foreground = Get-Brush $(switch ($Matches[1]) { 'Piège' { '#E3A008' } 'Astuce' { '#3FB950' } default { '#F4F4F6' } })
                    $body.Inlines.Add($h); $body.Inlines.Add((New-Object Windows.Documents.Run $Matches[2]))
                }
                else { $body.Inlines.Add((New-Object Windows.Documents.Run $line)) }
            }
            Add-AnimatedContent $card
        }
    }
    $ContentScroll.ScrollToTop()
}

# Même contenu en page HTML (à imprimer, enregistrer en PDF ou envoyer à un collègue).
function Open-HelpPage {
    $parts = foreach ($t in $HelpTopics) {
        "<h2>$(ConvertTo-HtmlText $t.Title)</h2>"
        foreach ($i in $t.Items) {
            $lines = foreach ($line in "$($i[1])" -split "`n") {
                if ($line -match '^(Piège|Astuce|À l''écran|Objectif)\s*:\s*(.*)$') { "<span class='k $(if ($Matches[1] -eq 'Piège') { 'warn' } elseif ($Matches[1] -eq 'Astuce') { 'tip' })'>$(ConvertTo-HtmlText $Matches[1]) :</span> $(ConvertTo-HtmlText $Matches[2])" }
                else { ConvertTo-HtmlText $line }
            }
            "<div class='q$(if ($t.Tutorial) { ' step' })'><b>$(ConvertTo-HtmlText $i[0])</b><p>$($lines -join '<br>')</p></div>"
        }
    }
    $html = @"
<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>Aide · XPhare</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;color:#1d1d22;background:#ececef;margin:0}
.page{max-width:860px;margin:24px auto;background:#fff;padding:36px 44px;box-shadow:0 2px 14px rgba(0,0,0,.1)}
header{border-bottom:3px solid #0067C0;padding-bottom:12px}
.brand{font-family:Consolas,monospace;font-weight:bold;font-size:15px}.brand i{color:#0067C0;font-style:normal;font-size:11px;margin-left:6px}
h1{font-size:26px;margin:8px 0 0}.sub{color:#666;font-size:13px;margin-top:4px}
h2{font-size:12px;letter-spacing:.1em;text-transform:uppercase;color:#0067C0;margin:26px 0 8px;font-family:Consolas,monospace}
.q{border-left:3px solid #e4e4e8;padding:4px 0 4px 12px;margin:0 0 10px}.q b{font-size:13.5px}.q p{margin:3px 0 0;font-size:13px;line-height:1.5;color:#333}
.q.step{border-left-color:#0067C0}.k{font-weight:bold}.k.warn{color:#a66c00}.k.tip{color:#1f7a37}
footer{margin-top:24px;font-size:10.5px;color:#999;text-align:center}
.tools{max-width:860px;margin:18px auto 0;text-align:right}button{background:#0067C0;color:#fff;border:0;padding:9px 18px;font-weight:bold;border-radius:4px;cursor:pointer}
@media print{body{background:#fff}.page{box-shadow:none;margin:0;padding:0;max-width:none}.tools{display:none}.q{page-break-inside:avoid}h2{page-break-after:avoid}}
</style></head>
<body><div class="tools"><button onclick="window.print()">IMPRIMER / PDF</button></div>
<div class="page"><header><div class="brand">XPhare<i>&#9632;</i></div><h1>Aide · XPhare</h1><div class="sub">Guide du technicien · version $ToolVersion</div></header>
$($parts -join "`n")
<footer>XPhare · version $ToolVersion</footer></div></body></html>
"@
    try {
        New-Item -ItemType Directory -Path $WorkDir -Force -ErrorAction SilentlyContinue | Out-Null
        $file = Join-Path $WorkDir 'Aide_XPhare.html'
        [IO.File]::WriteAllText($file, (ConvertTo-BrandHtml $html), (New-Object Text.UTF8Encoding $true))
        $script:LastHelpPage = $file
        if (-not $script:TroubleQuiet) { Start-Process $file }
    }
    catch { Write-Log "Aide non ouverte : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Page d''aide non créée (voir le journal)' 'err' }
}
#endregion
