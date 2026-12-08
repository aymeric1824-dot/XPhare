# XPhare

**XPhare est l'outil du technicien Windows : il prépare, diagnostique et répare un poste depuis une clé USB, sans rien installer, et laisse une trace propre au client.**

Un seul fichier PowerShell, aucune dépendance, en français. On branche la clé, on double-clique sur `XPhare.cmd`, et en une minute et demie on sait ce qui ne va pas sur le poste.

```mermaid
flowchart LR
    A[Brancher la clé] --> B[Tout analyser<br/>score de santé]
    B --> C[Corriger<br/>en un clic, annulable]
    C --> D[Fin d'intervention]
    D --> E[Rapport PDF<br/>avant / après]
    D --> F[Suivi GLPI<br/>+ PDF joint]
    D --> G[Mémoire du poste<br/>pour la prochaine visite]
```

![Contrôle du poste : score de santé et points à vérifier](docs/controle-du-poste.png)

## En images

| | |
|---|---|
| ![Diagnostic : chaque point avec sa correction](docs/diagnostic-securite.png) | ![Outils de l'intervention : rapport, ticket, procédures, audit, GLPI…](docs/diagnostic-outils.png) |
| **Diagnostic** : chaque point analysé, sa correction en un clic | **Outils de l'intervention** : rapport, ticket, procédures, audit, prise en main… |
| ![Vue d'ensemble du poste](docs/vue-poste.png) | ![Page remise au client, sans jargon](docs/rapport-client.png) |
| **Vue d'ensemble du poste** : Windows, mises à jour, antivirus, BitLocker, matériel | **Page pour le client** : avant / après, ce qui a été fait, ce qu'il reste à prévoir |
| ![Audit de sécurité ANSSI / NIS2](docs/audit-anssi.png) | |
| **Audit de sécurité** : guide d'hygiène de l'ANSSI, questions NIS2, plan d'action | |

*Captures prises sur un vrai poste ; nom du poste, compte et adresses remplacés par des valeurs fictives.*

## Ce que fait XPhare

**Préparer un poste**
- Installateurs et pilotes de la clé, logiciels téléchargés chez l'éditeur (winget), Microsoft 365, mises à jour Windows et du constructeur (HP, Dell, Lenovo), menu Démarrer, barre des tâches, applications par défaut, comptes, domaine, nettoyage.
- Un panier qui tourne seul : les questions sont posées au lancement, puis tout avance en parallèle, avec reprise automatique après chaque redémarrage.
- **Listes de logiciels** : un panier s'enregistre sous un nom (« Comptabilité », « Client Dupont ») et se recharge chez le client suivant.

**Diagnostiquer et réparer**
- Stabilité, performance, disque, réseau, Wi-Fi, bureautique, sécurité, matériel, coupures Bureau à distance (poste ou serveur RDS) : un **score de santé** et chaque point en défaut avec sa correction, en un clic, sauvegardée et annulable.
- **Procédures d'intervention** guidées : nouveau poste, PC lent, départ d'un salarié, après une attaque, revente. Les étapes automatiques sont lancées par l'outil ; le reste est à cocher. Tout est noté dans la fiche.
- **Mode explique-moi** : chaque point est expliqué en mots simples et chaque correction montre ce qu'elle va faire (commandes exactes) avant de la lancer. Idéal pour former un technicien débutant.
- **Mémoire des visites** : au branchement, l'outil rappelle le dernier passage sur ce poste et ce qui revient souvent chez ce client.

**Rendre compte**
- **Rapport PDF** pour le client, avec le **bilan avant / après** (espace libre, programmes au démarrage, durée du démarrage, score) et des explications sans jargon.
- **Temps gagné** estimé par intervention et cumulé sur le mois.
- **Journal des actions** horodaté, en page imprimable et CSV, avec son empreinte SHA-256 : une preuve en cas de litige ou pour l'assurance.
- **Audit de sécurité ANSSI / NIS2** : mesures du guide d'hygiène de l'ANSSI vérifiées sur le poste (lecture seule), questions d'organisation au client, taux de conformité et plan d'action par priorité. *C'est un état des lieux, pas une certification.*

**S'intégrer aux outils du métier**
- **GLPI** : la fiche de l'intervention est ajoutée en suivi du ticket et le rapport PDF y est joint (API REST).
- **Prise en main à distance** : l'Assistance rapide de Windows, ou l'outil de votre choix (AnyDesk, RustDesk…) réglé dans le catalogue.
- **Mise à jour en un clic** : l'outil vérifie au plus une fois par jour s'il existe une version plus récente sur ce dépôt et propose de l'installer, après vérification de son empreinte (et de sa signature quand la version en place est signée).

Une aide complète est intégrée (entrée « Aide » ou touche **F1**). Au premier lancement, un accueil propose d'analyser le poste tout de suite.

## Installation

1. Télécharger `XPhare.cmd`, `XPhare.ps1` et `XPhare_Catalogue.csv` dans un dossier de la clé USB (par exemple `Utilitaires`) ou dans `C:\Utilitaires`.
2. À côté, ranger les installateurs (`.exe`, `.msi`), pilotes (`.inf`), scripts (`.ps1`, `.cmd`, `.bat`), raccourcis (`.url`, `.lnk`) et favoris Chrome (`.html`) dans des sous-dossiers : chacun devient un dossier de l'outil.
3. Facultatif : à la racine de la clé, des dossiers `Préparation POSTE <client>` pour les fichiers propres à un client.
4. Double-cliquer sur `XPhare.cmd`.

Si l'outil a été téléchargé, Windows peut le bloquer : clic droit sur `XPhare.ps1` › Propriétés › cocher « Débloquer ».

### Prérequis

- Windows 10 ou 11, ou Windows Server.
- Windows PowerShell 5.1 (fourni avec Windows). Microsoft Edge pour les rapports en PDF.
- Droits administrateur pour la plupart des actions : l'outil propose de se relancer en administrateur avec une seule confirmation.

## Le catalogue

`XPhare_Catalogue.csv` s'ouvre dans Excel ou le Bloc-notes (ou dans l'éditeur intégré, menu Apparence). Une ligne par entrée : logiciels Internet, à désinstaller, applications du Store, alertes, serveurs du client, guides, procédures… et des réglages :

| Réglage | Exemple | Effet |
|---|---|---|
| `Partage` | `Réglage;Partage;\\serveur\XPhare` | Expérience et diagnostics partagés entre techniciens. |
| `Audit` | `Réglage;Audit;Oui` | Lecture seule : aucune correction. |
| `Antivirus` | `Réglage;Antivirus;Sophos*` | Antivirus exigé chez ce client. |
| `MiseAJour` | `Réglage;MiseAJour;Non` | Coupe la mise à jour en ligne (ou adresse d'un autre `version.json`). |
| `GLPI` | `Réglage;GLPI;https://glpi.client.fr` | Bouton « Envoyer dans GLPI ». |
| `PriseEnMain` | `Réglage;PriseEnMain;Outils\AnyDesk.exe` | Outil de prise en main à distance (sinon l'Assistance rapide). |

## Sécurité

- Aucun mot de passe n'est stocké. Les jetons GLPI sont gardés pour la séance ; s'ils sont enregistrés sur la clé, c'est **chiffrés par une phrase secrète** (AES-256, PBKDF2, HMAC-SHA256) qui n'est jamais enregistrée.
- Les logiciels téléchargés sont vérifiés par leur signature avant installation ; les installateurs de la clé peuvent être validés par empreinte SHA-256.
- Les mises à jour de l'outil sont vérifiées par leur empreinte SHA-256 (publiée dans `version.json`) et, si la version en place est signée, par la signature du même éditeur. L'ancienne version est gardée (`.bak`).
- Les scripts exécutés en administrateur passent par un dossier réservé aux administrateurs ; les fichiers partagés entre comptes sont refusés s'ils ont été créés par un autre compte.

## Fichiers de travail

L'outil écrit dans `C:\Temp\XPhare` (journaux, fiches, rapports), dans `C:\ProgramData\XPhare` (reprise après redémarrage, mesures de départ, visites) et, à côté de lui sur la clé, dans `XPhare_Durees.csv`, `XPhare_Demarrage.json`, `XPhare_Session.json`, `XPhare_Empreintes.csv`, `XPhare_Solutions*.csv`, `XPhare_Gains.csv`, `XPhare_Visites.csv`, `XPhare_GLPI.dat` (chiffré) et le dossier `Listes`. Les réglages du compte sont rangés sous `HKCU\Software\XPhare`.

## Développement

`XPhare.ps1` est assemblé à partir des modules du dossier `src` (un fichier par partie, numérotés dans l'ordre d'assemblage). Ne pas modifier `XPhare.ps1` directement.

| Dossier / fichier | Rôle |
|---|---|
| `src\NNN-*.ps1` | Les modules de l'outil. |
| `src\Construire.cmd` | Vérifie la syntaxe et recrée `XPhare.ps1` (`Construire.ps1 -Verifier` : contrôle seulement qu'il est à jour ; `-SansSignature` : ne pas signer). |
| `src\Publier.ps1` | Publie une version : numéro du jour, construction (signée si un certificat est présent), `version.json` avec l'empreinte. Usage : `Publier.ps1 -Notes "Ce qui change"`, puis commit et push. |
| `XPhare.cmd -Test` | Test automatique de l'interface, hors écran, avec simulations à la place des commandes destructives. |

**Signature du code** : si un certificat de signature de code est installé (ou désigné par la variable `XPHARE_CERT`), `Construire.ps1` signe `XPhare.ps1` avec horodatage. Les postes qui ont une version signée n'acceptent ensuite que les mises à jour signées par le même éditeur.

Le dossier `src` contient un fichier `.xphare-dev` : l'outil ne les propose jamais à l'installation.
