#region Diagnostic : journaux de Windows, historique de fiabilité, Windows et sauvegarde
# Thèmes « Journaux et fiabilité » (Events) et « Windows et sauvegarde » (System). Chaque problème trouvé porte
# une solution (propriété Solution, ou correction en un clic Fix) ; un problème inconnu reçoit la solution de
# thème : « Réparer automatiquement » (voir Get-RowSolution). Fonctions copiées dans l'analyse en arrière-plan.

# --- Base de connaissances des événements : « Source|n° » → titre, cause, solution, correction.
function Get-KnownEvents {
    $svc = 'Un service Windows ou d''un logiciel s''arrête ou ne démarre pas'
    $svcSol = 'redémarrer le poste ; si cela revient, mettre à jour ou réinstaller le logiciel qui fournit ce service (nom ci-dessus)'
    $gpo = 'vérifier la connexion au démarrage, puis lancer « gpupdate /force » et redémarrer'
    $tls = 'activer TLS 1.2 partout, puis mettre Windows à jour'
    $vc = 'installer les redistribuables Visual C++ (site de Microsoft), puis relancer le logiciel'
    $idx = 'Paramètres › Recherche › Options d''indexation avancées › Reconstruire'
    $sb = 'mettre à jour le BIOS (« Mises à jour du constructeur ») puis Windows Update, et redémarrer'
    $nv = 'installer le dernier pilote NVIDIA (site de NVIDIA ou du constructeur du PC)'
    $fs = 'vérifier le disque, puis sauvegarder les données si des erreurs sont trouvées'
    $msi = 'Une installation ou une mise à jour automatique de ce logiciel échoue et se relance en boucle'
    @{
        'Service Control Manager|7000'  = @{ Title = 'Service qui ne démarre pas'; Text = $svc; Solution = $svcSol; Fix = 'ServiceRestart' }
        'Service Control Manager|7009'  = @{ Title = 'Service trop lent à démarrer'; Text = 'Le service n''a pas répondu à temps au démarrage (disque lent, antivirus, logiciel défaillant)'; Solution = 'vérifier la vitesse du disque (thème Performance) puis mettre à jour le logiciel qui fournit ce service'; Fix = 'ServiceDelayed' }
        'Service Control Manager|7011'  = @{ Title = 'Service qui ne répond plus'; Text = $svc; Solution = $svcSol; Fix = 'ServiceDelayed' }
        'Service Control Manager|7023'  = @{ Title = 'Service arrêté sur une erreur'; Text = $svc; Solution = $svcSol; Fix = 'ServiceRestart' }
        'Service Control Manager|7024'  = @{ Title = 'Service arrêté sur une erreur'; Text = $svc; Solution = $svcSol; Fix = 'ServiceRestart' }
        'Service Control Manager|7031'  = @{ Title = 'Service arrêté brutalement'; Text = 'Le service a planté puis a été relancé par Windows'; Solution = $svcSol; Fix = 'ServiceRestart' }
        'Service Control Manager|7034'  = @{ Title = 'Service arrêté brutalement'; Text = 'Le service a planté sans être relancé'; Solution = $svcSol; Fix = 'ServiceRestart' }
        'Microsoft-Windows-DNS-Client|1014' = @{ Title = 'Résolution de noms qui échoue (DNS)'; Text = 'Le serveur DNS ne répond pas à temps : sites ou serveurs introuvables par moments'; Solution = 'renouveler IP et DNS ; si cela revient, thème Réseau approfondi (serveurs DNS un par un)'; Fix = 'DnsRenew' }
        'Microsoft-Windows-DNS-Client|1012' = @{ Title = 'Fichier hosts illisible ou absent'; Text = 'Windows n''arrive pas à lire le fichier hosts (supprimé, vide ou verrouillé)'; Solution = 'recréer le fichier hosts par défaut'; Fix = 'HostsReset' }
        'Microsoft-Windows-Time-Service|129' = @{ Title = 'Heure du poste non synchronisée'; Text = 'Aucun serveur de temps joignable : une heure fausse bloque Microsoft 365, les sites sécurisés et le domaine'; Solution = 'resynchroniser l''heure'; Fix = 'TimeSync' }
        'Microsoft-Windows-Time-Service|134' = @{ Title = 'Heure du poste non synchronisée'; Text = 'Le serveur de temps est introuvable (nom ou réseau)'; Solution = 'resynchroniser l''heure'; Fix = 'TimeSync' }
        'NETLOGON|5719'                 = @{ Title = 'Contrôleur de domaine injoignable'; Text = 'Au démarrage, le poste n''a pas trouvé de contrôleur de domaine (réseau pas prêt, VPN, Wi-Fi)'; Solution = 'vérifier le câble ou le Wi-Fi au démarrage ; portable hors du bureau : normal sans VPN ; sinon thème Session et compte'; Fix = 'DnsRenew' }
        'Microsoft-Windows-GroupPolicy|1129' = @{ Title = 'Stratégies de groupe non appliquées'; Text = 'Le réseau n''était pas prêt pour appliquer les stratégies'; Solution = $gpo; Fix = 'GpUpdate' }
        'Microsoft-Windows-GroupPolicy|1055' = @{ Title = 'Stratégies de groupe non appliquées'; Text = 'Le nom du poste ou du domaine n''a pas pu être résolu'; Solution = 'vérifier les DNS (ceux du domaine en premier), puis « gpupdate /force »'; Fix = 'DnsRenew' }
        'Microsoft-Windows-GroupPolicy|1058' = @{ Title = 'Stratégies de groupe illisibles'; Text = 'Le dossier SYSVOL du domaine n''est pas joignable'; Solution = 'vérifier l''accès au contrôleur de domaine (thème Session et compte) ; plusieurs postes touchés : serveur à vérifier'; Fix = 'GpUpdate' }
        'Schannel|36887'                = @{ Title = 'Connexions sécurisées refusées (TLS)'; Text = 'Un serveur a refusé la connexion sécurisée : logiciel ou poste trop ancien pour ses exigences'; Solution = $tls; Fix = 'StrongCrypto' }
        'Schannel|36874'                = @{ Title = 'Connexions sécurisées refusées (TLS)'; Text = 'Aucun protocole sécurisé commun avec le serveur'; Solution = $tls; Fix = 'StrongCrypto' }
        'Schannel|36871'                = @{ Title = 'Erreur du chiffrement Windows (TLS)'; Text = 'Windows n''arrive pas à établir une connexion sécurisée'; Solution = $tls; Fix = 'StrongCrypto' }
        'Microsoft-Windows-Kernel-PnP|219' = @{ Title = 'Pilote qui ne se charge pas'; Text = 'Un périphérique n''a pas pu être démarré avec le poste'; Solution = 'relancer la détection ; si cela revient, « Mises à jour du constructeur »'; Fix = 'PnpRescan' }
        'Microsoft-Windows-Security-SPP|8198' = @{ Title = 'Activation de Windows qui échoue'; Text = 'Le service de licence n''a pas pu activer Windows'; Solution = 'réessayer l''activation (connexion Internet nécessaire)'; Fix = 'ActivationTry' }
        'Ntfs|55'                       = @{ Title = 'Système de fichiers abîmé'; Text = 'Windows a trouvé une incohérence sur le disque'; Solution = $fs; Fix = 'DiskScan' }
        'Microsoft-Windows-Ntfs|55'     = @{ Title = 'Système de fichiers abîmé'; Text = 'Windows a trouvé une incohérence sur le disque'; Solution = $fs; Fix = 'DiskScan' }
        'Microsoft-Windows-Dhcp-Client|1001' = @{ Title = 'Pas d''adresse IP reçue (DHCP)'; Text = 'La box ou le serveur DHCP n''a pas répondu'; Solution = 'renouveler IP et DNS ; si cela revient, redémarrer la box ou vérifier le câble et le Wi-Fi'; Fix = 'DnsRenew' }
        'Microsoft-Windows-Dhcp-Client|1002' = @{ Title = 'Pas d''adresse IP reçue (DHCP)'; Text = 'Le bail DHCP a été refusé'; Solution = 'renouveler IP et DNS'; Fix = 'DnsRenew' }
        'Tcpip|4199'                    = @{ Title = 'Conflit d''adresse IP'; Text = 'Un autre appareil du réseau utilise la même adresse'; Solution = 'renouveler IP et DNS ; adresse fixe : en choisir une hors de la plage de la box'; Fix = 'DnsRenew' }
        'Microsoft-Windows-TPM-WMI|1796' = @{ Title = 'Mise à jour Secure Boot en attente'; Text = 'Windows n''a pas pu mettre à jour les certificats du démarrage sécurisé'; Solution = $sb; Fix = 'DriverUpdate' }
        'Microsoft-Windows-TPM-WMI|1801' = @{ Title = 'Mise à jour Secure Boot en attente'; Text = 'Les certificats du démarrage sécurisé doivent être renouvelés'; Solution = $sb; Fix = 'DriverUpdate' }
        'SideBySide|33'                 = @{ Title = 'Logiciel qui ne se lance pas (Visual C++)'; Text = 'Une bibliothèque Microsoft Visual C++ manque'; Solution = $vc; Fix = 'VcRedist' }
        'SideBySide|35'                 = @{ Title = 'Logiciel qui ne se lance pas (Visual C++)'; Text = 'Une bibliothèque Microsoft Visual C++ manque'; Solution = $vc; Fix = 'VcRedist' }
        '.NET Runtime|1026'             = @{ Title = 'Logiciel .NET qui plante'; Text = 'Un logiciel écrit en .NET s''est arrêté sur une erreur'; Solution = 'bouton : mise à jour ou réparation du logiciel en cause, puis désinstallation proposée s''il plante encore'; Fix = 'AppRepair'; ArgRegex = 'Application\s*:\s*(\S+\.exe)' }
        'Microsoft-Windows-User Profiles Service|1511' = @{ Title = 'Profil temporaire'; Text = 'Le profil de l''utilisateur n''a pas pu être chargé : session temporaire, documents absents'; Solution = 'ne rien enregistrer dans cette session ; analyser le thème Session et compte (profil en double ou abîmé)' }
        'Microsoft-Windows-User Profiles Service|1515' = @{ Title = 'Profil temporaire'; Text = 'Windows a ouvert une sauvegarde du profil'; Solution = 'analyser le thème Session et compte (profil en double ou abîmé)' }
        'ESENT|455'                     = @{ Title = 'Base de la Recherche Windows abîmée'; Text = 'L''index de recherche ne s''ouvre plus : recherche de fichiers et d''Outlook incomplète'; Solution = $idx; Fix = 'SearchReset' }
        'ESENT|489'                     = @{ Title = 'Base de la Recherche Windows abîmée'; Text = 'Fichier de l''index de recherche illisible'; Solution = $idx; Fix = 'SearchReset' }
        'Microsoft-Windows-Search|3602'    = @{ Title = 'Base de la Recherche Windows abîmée'; Text = 'L''index de recherche ne se répare plus tout seul : le service s''arrête et redémarre'; Solution = $idx; Fix = 'SearchReset' }
        'Microsoft-Windows-Search|7042'    = @{ Title = 'Base de la Recherche Windows abîmée'; Text = 'L''index de recherche ne se répare plus tout seul : le service s''arrête et redémarre'; Solution = $idx; Fix = 'SearchReset' }
        'storahci|129'                  = @{ Title = 'Disque qui ne répond plus par moments'; Text = 'Le contrôleur de disque a dû être réinitialisé : blocages de quelques secondes'; Solution = 'mettre à jour le pilote de stockage et le micrologiciel du SSD (« Mises à jour du constructeur »), puis vérifier le disque'; Fix = 'DiskScan' }
        'stornvme|129'                  = @{ Title = 'Disque qui ne répond plus par moments'; Text = 'Le SSD NVMe a dû être réinitialisé : blocages de quelques secondes'; Solution = 'mettre à jour le micrologiciel du SSD et le BIOS (« Mises à jour du constructeur »)'; Fix = 'DriverUpdate' }
        'nvlddmkm|13'                   = @{ Title = 'Pilote graphique NVIDIA en erreur'; Text = 'Le pilote de la carte graphique a rencontré une erreur'; Solution = $nv; Fix = 'DriverUpdate' }
        'nvlddmkm|14'                   = @{ Title = 'Pilote graphique NVIDIA en erreur'; Text = 'Le pilote de la carte graphique a rencontré une erreur'; Solution = $nv; Fix = 'DriverUpdate' }
        'volmgr|46'                     = @{ Title = 'Rapports d''écran bleu non enregistrés'; Text = 'Le fichier d''échange ne permet pas d''écrire le rapport en cas d''écran bleu'; Solution = 'laisser Windows gérer le fichier d''échange (Paramètres système avancés › Performances › Mémoire virtuelle)'; Fix = 'PagefileAuto' }
        'Microsoft-Windows-Windows Firewall With Advanced Security|2042' = @{ Title = 'Configuration du pare-feu illisible'; Text = 'Le pare-feu n''a pas pu relire sa configuration (souvent sans conséquence au démarrage)'; Solution = 'vérifier que le pare-feu est actif (thème Sécurité) ; si l''erreur revient chaque jour ou si des logiciels sont bloqués, réactiver le pare-feu, puis en dernier recours le réinitialiser (netsh advfirewall reset, règles du client à refaire)'; Fix = 'Firewall' }
        'MsiInstaller|11722'            = @{ Title = 'Installation qui échoue'; Text = "$msi (erreur 1722 : une étape du programme d'installation a échoué)"; Solution = 'mettre à jour ou réparer le logiciel (Paramètres › Applications › Modifier › Réparer) ; logiciel Xbox ou jeux : réinstaller « Gaming Services » et l''application Xbox depuis le Microsoft Store ; sinon le désinstaller s''il ne sert pas'; Fix = 'AppRepair' }
        'MsiInstaller|11714'            = @{ Title = 'Installation qui échoue'; Text = "$msi (erreur 1714 : l'ancienne version ne peut pas être retirée)"; Solution = 'désinstaller l''ancienne version, que la réparation ne peut pas retirer : la mise à jour automatique installe ensuite la nouvelle'; Fix = 'AppUninstall' }
        'MsiInstaller|11603'            = @{ Title = 'Installation qui échoue'; Text = "$msi (erreur 1603 : erreur grave pendant l'installation)"; Solution = 'redémarrer, libérer de la place, puis relancer l''installation en administrateur avec l''antivirus en surveillance ; sinon chercher le code avec le nom du logiciel'; Fix = 'AppRepair' }
        'MsiInstaller|11706'            = @{ Title = 'Installation qui échoue'; Text = "$msi (erreur 1706 : le paquet d'installation d'origine est introuvable)"; Solution = 'réparer le logiciel (nouvelle version complète) ; s''il échoue encore, le désinstaller'; Fix = 'AppRepair' }
        'Microsoft-Windows-DeviceAssociationService|3508' = @{ Title = 'Appareil qui ne s''associe pas'; Text = 'Windows n''arrive pas à associer un appareil (Bluetooth, écran sans fil, imprimante réseau)'; Solution = 'relancer le Bluetooth, puis retirer l''appareil dans Paramètres › Bluetooth et appareils et l''associer de nouveau'; Fix = 'BluetoothStart' }
        'Microsoft-Windows-DeviceAssociationService|3509' = @{ Title = 'Appareil qui ne s''associe pas'; Text = 'L''association d''un appareil a échoué (Bluetooth, écran sans fil, imprimante réseau)'; Solution = 'relancer le Bluetooth, puis retirer l''appareil dans Paramètres › Bluetooth et appareils et l''associer de nouveau'; Fix = 'BluetoothStart' }
        'MsiInstaller|1024'             = @{ Title = 'Correctif d''installation refusé'; Text = $msi; Solution = 'relancer la mise à jour du logiciel en administrateur, ou télécharger la dernière version complète chez l''éditeur'; Fix = 'AppRepair' }
        'OVRServiceLauncher|0'          = @{ Title = 'Service Meta Quest (Oculus) instable'; Text = 'Le service du casque de réalité virtuelle s''arrête et se relance'; Solution = 'mettre à jour l''application Meta Quest Link ; si le casque ne sert pas sur ce poste, la désinstaller (Paramètres › Applications)'; Fix = 'AppRepair'; Arg = 'Oculus' }
    }
}

# Événements sans intérêt (bruit connu) ou déjà expliqués par un autre thème (écrans bleus, disque, plantages, mises à jour).
function Get-EventIgnoreList {
  # DCOM 10005 / 10029 : service lancé à la demande pendant l'arrêt du PC (erreur 1115) ou refus d'activation sans effet visible.
  @('Microsoft-Windows-DistributedCOM|10016', 'Microsoft-Windows-DistributedCOM|10010', 'Microsoft-Windows-DistributedCOM|10005', 'Microsoft-Windows-DistributedCOM|10029', 'Microsoft-Windows-WMI|10', 'Microsoft-Windows-Perflib|*',
               'Microsoft-Windows-AppModel-Runtime|*', 'Microsoft-Windows-RestartManager|*', 'Microsoft-Windows-Kernel-Power|41', 'Microsoft-Windows-WER-SystemErrorReporting|*',
               'Microsoft-Windows-WHEA-Logger|*', 'disk|*', 'Application Error|1000', 'Application Hang|1002', 'Display|4101', 'EventLog|6008',
               'Microsoft-Windows-WindowsUpdateClient|*', 'Windows Error Reporting|*', 'Microsoft-Windows-Kernel-Processor-Power|*', 'Microsoft-Windows-WLAN-AutoConfig|*')
}

# Événements regroupés par source, n° et service concerné (Service Control Manager : un groupe par service).
function Group-DiagEvents($Events, [string[]]$Ignore) {
    $groups = @{}
    foreach ($e in @($Events)) {
        $key = "$($e.ProviderName)|$($e.Id)"
        if (@($Ignore | Where-Object { $key -like $_ }).Count) { continue }
        # Service Control Manager : nom du service = premier champ non numérique (7009 / 7011 commencent par le délai en ms).
        $svc = if ($e.ProviderName -eq 'Service Control Manager' -and $e.Properties) { "$(@($e.Properties | ForEach-Object { "$($_.Value)".Trim() } | Where-Object { $_ -and $_ -notmatch '^\d+$' })[0])" } else { '' }
        # MsiInstaller : logiciel concerné, lu dans « Product: Nom -- Error … ».
        if ($e.ProviderName -eq 'MsiInstaller') { $m = [regex]::Match("$($e.Message) $(@($e.Properties | Select-Object -First 1 | ForEach-Object Value))", 'Product: (.+?) --'); if ($m.Success) { $svc = $m.Groups[1].Value.Trim() } }
        $g = "$key|$svc"
        if (-not $groups.ContainsKey($g)) { $groups[$g] = @{ Key = $key; Service = $svc; List = New-Object System.Collections.ArrayList } }
        [void]$groups[$g].List.Add($e)
    }
    @($groups.Values)
}

# Événements (ProviderName, Id, Level, TimeCreated, Message, Properties) → lignes de diagnostic.
# Connus : titre, cause et solution. Inconnus répétés (2 fois au moins) : signalés, solution de secours à l'affichage.
function ConvertTo-EventRows($Events, $Known, [string[]]$Ignore, [int]$Days = 7, [int]$MaxUnknown = 6) {
    $rows = New-Object System.Collections.ArrayList
    $unknown = New-Object System.Collections.ArrayList
    foreach ($g in (Group-DiagEvents $Events $Ignore)) {
        $list = @($g.List | Sort-Object TimeCreated -Descending)
        $when = "$($list.Count) fois en $Days jours, dernier le {0:dd/MM à HH:mm}" -f $list[0].TimeCreated
        $state = if (@($list | Where-Object { $_.Level -eq 1 }).Count -or $list.Count -ge 10) { 'err' } else { 'warn' }
        $svc = if ($g.Service) { " : $($g.Service)" } else { '' }
        if ($Known.ContainsKey($g.Key)) {
            $k = $Known[$g.Key]
            $r = New-DiagRow "$($k.Title)$svc" $state "$when · $($k.Text)" $k.Fix ('evt-' + (ConvertTo-DiagSlug "$($g.Key) $($g.Service)"))
            $r | Add-Member NoteProperty Solution $k.Solution
            $r | Add-Member NoteProperty LastSeen $list[0].TimeCreated
            # Cible de la correction : fixée, service ou logiciel du groupe, ou lue dans le message.
            $arg = if ($k.Arg) { $k.Arg } elseif ($g.Service) { $g.Service } elseif ($k.ArgRegex) { $m = [regex]::Match("$($list[0].Message)", $k.ArgRegex); if ($m.Success) { $m.Groups[1].Value } }
            if ($arg) { $r | Add-Member NoteProperty FixArg "$arg" }
            [void]$rows.Add($r)
        }
        elseif ($list.Count -ge 2) {
            $msg = "$(@("$($list[0].Message)" -split "`r?`n" | Where-Object { $_.Trim() })[0])"
            if ($msg.Length -gt 140) { $msg = $msg.Substring(0, 140) + '…' }
            $p, $id = $g.Key -split '\|'
            [void]$unknown.Add([pscustomobject]@{ Count = $list.Count; Row = (New-DiagRow "Erreur répétée : $p (n° $id)$svc" 'warn' "$when$(if ($msg) { " · $msg" })" $null ('evt-' + (ConvertTo-DiagSlug $g.Key))) })
        }
    }
    $sorted = @($rows | Sort-Object @{ Expression = { if ($_.State -eq 'err') { 0 } else { 1 } } }, Label)
    @($sorted + @($unknown | Sort-Object Count -Descending | Select-Object -First $MaxUnknown | ForEach-Object Row))
}

# Installations de « Microsoft GameInput » et « Xbox Service » en échec : une seule ligne, avec leur vraie cause (Gaming
# Services les relance à chaque démarrage). Gaming Services retiré depuis : ces erreurs ne concernent plus le poste.
function Merge-GamingRows($Rows, [bool]$HasGaming) {
    $hit = @($Rows | Where-Object { "$($_.Id)" -match '^(evt-msiinstaller|rel-inst-)' -and "$($_.FixArg)" -match '^(Microsoft GameInput|Xbox Service|Gaming Services)$' })
    if (-not $hit.Count) { return $Rows }
    $keep = @($Rows | Where-Object { $hit -notcontains $_ })
    if (-not $HasGaming) { return $keep }
    $n = [int](@($hit | ForEach-Object { if ("$($_.Detail)" -match '^(\d+) ') { [int]$Matches[1] } }) | Measure-Object -Maximum).Maximum
    $last = @($hit | Where-Object { $_.PSObject.Properties['LastSeen'] } | ForEach-Object LastSeen | Sort-Object -Descending)[0]
    $names = @($hit | ForEach-Object FixArg | Sort-Object -Unique) -join ' et '
    $r = New-DiagRow 'Gaming Services (Xbox) : installation en échec' 'warn' "$n fois en 7 jours$(if ($last) { ', dernier le {0:dd/MM à HH:mm}' -f $last }) · Gaming Services relance l'installation de $names à chaque démarrage et elle échoue · sans effet hors des jeux Xbox" 'GamingRepair' 'evt-gaming'
    $r | Add-Member NoteProperty Solution 'les désinstaller ne sert à rien, Gaming Services recommence : réparer si quelqu''un joue avec l''application Xbox, sinon retirer Gaming Services (le bouton demande lequel)'
    if ($last) { $r | Add-Member NoteProperty LastSeen $last }
    @($keep) + $r
}

# Lignes des services (cible FixArg) comparées aux services du poste (Name, DisplayName, PathName) : service
# supprimé depuis → « OK » ; programme absent → désactiver le service ; service de Windows → la réparation système suit.
function Update-ServiceRows($Rows, $Services, [string]$WinDir = $env:windir, [scriptblock]$Exists = { param($f) Test-Path -LiteralPath $f }) {
    # Services de Windows lancés à la demande : arrêt « demande non prise en charge » sans conséquence.
    $onDemand = 'MapsBroker'
    foreach ($r in @($Rows | Where-Object { $_.Fix -in 'ServiceRestart', 'ServiceDelayed' -and $_.PSObject.Properties['FixArg'] })) {
        $svc = @($Services | Where-Object { $_.Name -eq $r.FixArg -or $_.DisplayName -eq $r.FixArg })[0]
        if (-not $svc) { $r.State = 'ok'; $r.Detail += ' · service désinstallé depuis : plus rien à faire'; continue }
        $exe = "$($svc.PathName)" -replace '^"([^"]+)".*$', '$1' -replace '^(.+?\.exe).*$', '$1'
        # Service lancé à la demande, qui s'arrête seul quand il n'a rien à faire : le passer en manuel.
        if ($svc.Name -in $onDemand) { $r.Fix = 'ServiceManual'; $r.Solution = 'service lancé à la demande par Windows : son arrêt n''est pas une panne ; le passer en démarrage manuel'; continue }
        # Ancien service de mise à jour de Google, remplacé par GoogleUpdater : il expire à chaque démarrage.
        if ($svc.Name -in 'gupdate', 'gupdatem' -and (& $Exists (Join-Path (Split-Path (Split-Path $exe -Parent) -Parent) 'GoogleUpdater'))) { $r.Fix = 'ServiceManual'; $r.Solution = 'ancien service de mise à jour de Google, remplacé par GoogleUpdater : le passer en démarrage manuel'; continue }
        # Service relancé depuis (par Windows ou à la main) et qui tourne : pas de redémarrage forcé proposé.
        if ("$($svc.State)" -eq 'Running' -and $r.Fix -eq 'ServiceRestart') { $r.Fix = $null; $r.Detail += ' · le service tourne de nouveau : surveiller s''il retombe'; continue }
        if ($exe -like "$WinDir\*") { if ($r.Fix -eq 'ServiceRestart') { $r.Fix = 'ServiceRestartWin' } }
        elseif ($exe -match '^[A-Za-z]:\\' -and -not (& $Exists $exe)) { $r.Fix = 'ServiceDisable'; $r.Solution = "le programme de ce service n'existe plus ($exe) : logiciel mal désinstallé ; désactiver le service" }
    }
}

# --- Historique de fiabilité : plantages par logiciel et installations échouées, chacun avec sa solution.
function Get-CrashAdvice([string]$Product) {
    $p = $Product.ToLower()
    if ($p -match '^(winword|excel|outlook|powerpnt|onenote|msaccess|mspub|visio|winproj)\.exe$') { return @{ Text = 'réparer Office (réparation rapide), puis désactiver les compléments récents (Fichier › Options › Compléments) si cela revient'; Fix = 'OfficeRepair' } }
    if ($p -match '^(ms-teams|teams)\.exe$') { return @{ Text = 'vider le cache Teams, puis mettre Teams à jour'; Fix = 'TeamsCache' } }
    if ($p -match '^(chrome|msedge|firefox)\.exe$') { return @{ Text = 'vider le cache des navigateurs et désactiver les extensions récentes'; Fix = 'BrowserCache' } }
    if ($p -match '^(explorer|searchhost|startmenuexperiencehost|shellexperiencehost)\.exe$') { return @{ Text = 'Explorateur ou menu Démarrer : souvent une extension du clic droit ou un fichier système abîmé ; lancer la réparation système'; Fix = 'SystemRepair' } }
    if ($p -match '^audiodg\.exe$') { return @{ Text = 'composant audio de Windows : le plantage vient du pilote audio ou des effets sonores du constructeur ; installer les pilotes, puis redémarrer le son'; Fix = 'DriverUpdate' } }
    if ($p -match '^spoolsv\.exe$') { return @{ Text = 'service d''impression : débloquer les impressions, puis réinstaller le pilote de l''imprimante en cause'; Fix = 'Spooler' } }
    if ($p -match '^(svchost|dwm|lsass|csrss|winlogon|services|rundll32|dllhost|taskhostw|sihost|ctfmon|fontdrvhost|wmiprvse|conhost)\.exe$') { return @{ Text = 'composant de Windows : réparer les fichiers système'; Fix = 'SystemRepair' } }
    if ($p -match '^onedrive\.exe$') { return @{ Text = 'relancer OneDrive ; si cela revient, le réinitialiser (onedrive.exe /reset) puis le relancer'; Fix = 'OneDriveStart' } }
    @{ Text = "réparer $Product : mise à jour (winget) ou réparation (Windows Installer) ; s'il plante encore ensuite, le bouton propose de le désinstaller"; Fix = 'AppRepair'; Arg = $Product }
}

# Correction des plantages d'un logiciel. Module fautif d'un autre logiciel (hors Windows et hors dossier du programme) :
# c'est lui qu'il faut réparer (complément, antivirus, utilitaire du constructeur…). Sinon le programme lui-même.
function Get-CrashFix([string]$Product, [string]$AppPath, [string]$ModulePath) {
    $a = Get-CrashAdvice $Product
    $win = "$env:windir".TrimEnd('\')
    $appDir = if ($AppPath -match '\\') { Split-Path $AppPath -Parent } else { '' }
    if ($ModulePath -match '^[A-Za-z]:\\' -and $ModulePath -notlike "$win\*" -and -not ($appDir -and $ModulePath -like "$appDir\*")) {
        $mod = Split-Path $ModulePath -Leaf
        return @{ Text = "le plantage vient de $mod, qui appartient à un autre logiciel : le réparer (mise à jour ou réparation), puis le désinstaller s'il fait encore planter $Product"; Fix = 'AppRepair'; Arg = $ModulePath }
    }
    if ($a.Fix -ne 'AppRepair') { return @{ Text = $a.Text; Fix = $a.Fix; Arg = $null } }
    if ($AppPath -like "$win\*") { return @{ Text = "$Product est un composant de Windows : réparer les fichiers système"; Fix = 'SystemRepair'; Arg = $null } }
    @{ Text = $a.Text; Fix = 'AppRepair'; Arg = $(if ($AppPath -match '^[A-Za-z]:\\') { $AppPath } else { $Product }) }
}

# Événements Application Error (1000) et Application Hang (1002) → une ligne par logiciel planté au moins $Min fois,
# avec le module fautif et la correction (réparer le logiciel en cause, puis le désinstaller s'il plante encore).
function ConvertTo-CrashRows($Events, [int]$Days = 30, [int]$Max = 4, [int]$Min = 3) {
    $rows = New-Object System.Collections.ArrayList
    foreach ($g in @(@($Events) | Group-Object { "$($_.Properties[0].Value)" } | Where-Object { $_.Name -and $_.Count -ge $Min } | Sort-Object Count -Descending | Select-Object -First $Max)) {
        $err = @($g.Group | Where-Object Id -eq 1000)
        $hang = @($g.Group | Where-Object Id -eq 1002).Count
        $last = ($g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated
        $appPath = @($err | ForEach-Object { "$($_.Properties[10].Value)" } | Where-Object { $_ -match '\\' })[0]
        $mods = @($err | ForEach-Object { [pscustomobject]@{ Name = "$($_.Properties[3].Value)"; Path = "$($_.Properties[11].Value)" } } | Where-Object { $_.Name -and $_.Name -ne 'unknown' } | Group-Object Name | Sort-Object Count -Descending)
        $cf = Get-CrashFix $g.Name "$appPath" $(if ($mods.Count) { "$($mods[0].Group[0].Path)" })
        $detail = '{0} fois{1}, dernier le {2:dd/MM à HH:mm}{3}' -f $g.Count, $(if ($hang) { " dont $hang blocage(s)" }), $last, $(if ($mods.Count) { " · module fautif : $($mods[0].Name)" })
        # Plus rien depuis une semaine : à surveiller, plus une panne en cours.
        $quiet = [int][math]::Floor(((Get-Date) - $last).TotalDays)
        if ($quiet -ge 7) { $detail += " · plus aucun depuis $quiet jours" }
        $r = New-DiagRow "Plantages de $($g.Name) · $Days jours" $(if ($g.Count -ge 10 -and $quiet -lt 7) { 'err' } else { 'warn' }) $detail $cf.Fix ('crash-' + (ConvertTo-DiagSlug $g.Name))
        $r | Add-Member NoteProperty Solution $cf.Text
        $r | Add-Member NoteProperty LastCrash $last
        if ($cf.Arg) { $r | Add-Member NoteProperty FixArg "$($cf.Arg)" }
        [void]$rows.Add($r)
    }
    @($rows)
}

# Enregistrements (SourceName, ProductName, EventIdentifier, TimeGenerated) → lignes, logiciel par logiciel.
function ConvertTo-ReliabilityRows($Records, [int]$Days = 30, [int]$Max = 6) {
    $recs = @($Records)
    $crash = @($recs | Where-Object { $_.SourceName -in 'Application Error', 'Application Hang' -and $_.ProductName })
    $rows = New-Object System.Collections.ArrayList
    foreach ($g in @($crash | Group-Object { "$($_.ProductName)".Trim() } | Sort-Object Count -Descending | Select-Object -First $Max)) {
        $last = ($g.Group | Sort-Object TimeGenerated -Descending | Select-Object -First 1).TimeGenerated
        $hang = @($g.Group | Where-Object SourceName -eq 'Application Hang').Count
        $path = @($g.Group | ForEach-Object { [regex]::Match("$($_.Message)", '[A-Za-z]:\\[^\r\n"]+?\.exe').Value } | Where-Object { $_ })[0]
        $a = Get-CrashFix $g.Name "$path" ''
        $quiet = [int][math]::Floor(((Get-Date) - $last).TotalDays)
        $r = New-DiagRow "Plantages de $($g.Name) · $Days jours" $(if ($g.Count -ge 5 -and $quiet -lt 7) { 'err' } else { 'warn' }) ("{0} fois{1}, dernier le {2:dd/MM à HH:mm}{3}" -f $g.Count, $(if ($hang) { " dont $hang blocage(s)" }), $last, $(if ($quiet -ge 7) { " · plus aucun depuis $quiet jours" })) $a.Fix ('rel-' + (ConvertTo-DiagSlug $g.Name))
        $r | Add-Member NoteProperty Solution $a.Text
        $r | Add-Member NoteProperty LastCrash $last
        if ($a.Arg) { $r | Add-Member NoteProperty FixArg "$($a.Arg)" }
        [void]$rows.Add($r)
    }
    # Installations échouées : une ligne par logiciel, réparation (mise à jour ou Windows Installer) en un clic.
    foreach ($g in @($recs | Where-Object { $_.SourceName -eq 'MsiInstaller' -and $_.EventIdentifier -eq 11708 -and $_.ProductName } | Group-Object { "$($_.ProductName)".Trim() } | Sort-Object Count -Descending | Select-Object -First 4)) {
        $last = ($g.Group | Sort-Object TimeGenerated -Descending | Select-Object -First 1).TimeGenerated
        $r = New-DiagRow "Installation échouée : $($g.Name) · $Days jours" 'warn' ("{0} échec(s), dernier le {1:dd/MM à HH:mm}" -f $g.Count, $last) 'AppRepair' ('rel-inst-' + (ConvertTo-DiagSlug $g.Name))
        $r | Add-Member NoteProperty Solution "réparer $($g.Name) (mise à jour ou réparation), puis le désinstaller si l'installation échoue encore"
        $r | Add-Member NoteProperty FixArg $g.Name
        [void]$rows.Add($r)
    }
    @($rows)
}

function Get-DiagJournals {
    $rows = New-Object System.Collections.ArrayList
    $knownEv = Get-KnownEvents
    $ev = @(foreach ($log in 'System', 'Application') { Get-DiagEvents $log -Days 7 -Level 1, 2 })
    # Avertissements connus (heure non synchronisée, DNS qui expire, périphérique) : niveau 3, gardés seulement s'ils sont connus.
    $ev += @(Get-DiagEvents 'System' 'Microsoft-Windows-Time-Service', 'Microsoft-Windows-DNS-Client', 'Microsoft-Windows-Kernel-PnP' -Days 7 -Level 3 |
        Where-Object { $knownEv.ContainsKey("$($_.ProviderName)|$($_.Id)") })
    $found = @(ConvertTo-EventRows $ev $knownEv (Get-EventIgnoreList) 7)
    Update-ServiceRows $found @(Get-CimInstance Win32_Service -Property Name, DisplayName, PathName, State -ErrorAction SilentlyContinue)
    $known = @($found | Where-Object { $_.PSObject.Properties['Solution'] }).Count
    # Synthèse toujours « ok » : chaque problème trouvé a sa propre ligne (et compte une seule fois dans le score).
    [void]$rows.Add((New-DiagRow 'Journaux de Windows · 7 jours' 'ok' $(
        if ($found.Count) { "$($ev.Count) erreur(s) lue(s) · $($found.Count) problème(s) répété(s) ou connu(s), dont $known expliqué(s) ci-dessous" } else { "$($ev.Count) erreur(s) lue(s), aucune répétée ni connue" })))
    foreach ($r in $found) { [void]$rows.Add($r) }
    try {
        $since = [Management.ManagementDateTimeConverter]::ToDmtfDateTime((Get-Date).AddDays(-30))
        $rec = @(Get-CimInstance Win32_ReliabilityRecords -Filter "TimeGenerated > '$since'" -Property SourceName, ProductName, EventIdentifier, TimeGenerated, Message -ErrorAction Stop)
        $rel = @(ConvertTo-ReliabilityRows $rec 30)
        if ($rel.Count) { foreach ($r in $rel) { [void]$rows.Add($r) } }
        else { [void]$rows.Add((New-DiagRow 'Historique de fiabilité · 30 jours' 'ok' 'Aucun plantage de logiciel ni installation échouée')) }
    }
    catch { [void]$rows.Add((New-DiagRow 'Historique de fiabilité · 30 jours' 'ok' 'Historique illisible sur ce poste (service de fiabilité désactivé)')) }
    Merge-GamingRows @($rows) ([bool](Get-Service GamingServices -ErrorAction SilentlyContinue))
}

# --- Windows et sauvegarde.
function Get-BackupSoftwarePatterns {
    @('Veeam*', 'Acronis*', 'Macrium*', '*Active Backup*', 'Cobian*', 'Backblaze*', 'Carbonite*', 'EaseUS Todo*', 'AOMEI*', 'Datto*', '*Cove Data*', 'Arcserve*', 'Duplicati*', 'Paragon Backup*', 'Uranium Backup*', 'Atempo*')
}
# Sauvegarde des documents : dossier Documents dans OneDrive, Historique des fichiers, ou logiciel de sauvegarde installé.
function Get-BackupState([string]$DocsPath, [string[]]$Apps, [bool]$FileHistory, [string[]]$Patterns) {
    $how = @()
    if ($DocsPath -match '\\OneDrive') { $how += 'dossier Documents sauvegardé dans OneDrive' }
    if ($FileHistory) { $how += 'Historique des fichiers activé' }
    $soft = @($Apps | Where-Object { $n = $_; @($Patterns | Where-Object { $n -like $_ }).Count } | Sort-Object -Unique)
    if ($soft.Count) { $how += "logiciel de sauvegarde : $(($soft | Select-Object -First 2) -join ', ')" }
    if ($how.Count) { return @{ State = 'ok'; Detail = $how -join ' · ' } }
    @{ State = 'warn'; Detail = 'Aucune sauvegarde des documents détectée sur ce poste'
       Solution = 'activer la sauvegarde des dossiers dans OneDrive (Paramètres de OneDrive › Synchronisation et sauvegarde), ou l''Historique des fichiers sur un disque externe, ou la solution de sauvegarde du client' }
}

# Points de restauration (dates) : aucun, ou le dernier trop ancien.
function Get-RestoreState($Points, [datetime]$Now = (Get-Date), [int]$MaxDays = 30) {
    $list = @($Points | Where-Object { $_ })
    if (-not $list.Count) { return @{ State = 'warn'; Detail = 'Aucun point de restauration : impossible de revenir en arrière après une mise à jour ou un pilote raté' } }
    $last = ($list | Sort-Object -Descending | Select-Object -First 1)
    $days = ($Now.Date - $last.Date).Days
    if ($days -gt $MaxDays) { return @{ State = 'warn'; Detail = ('Dernier point de restauration le {0:dd/MM/yyyy}, il y a {1} jours' -f $last, $days) } }
    @{ State = 'ok'; Detail = ('{0} point(s), dernier le {1:dd/MM/yyyy}' -f $list.Count, $last) }
}

# Fin du journal de vérification des fichiers système (CBS.log) : corruption signalée ou non ; $null si illisible.
# Dernière vérification seulement (« [SR] Beginning Verify » pour SFC, « Checking System Update Readiness » pour DISM) :
# les corruptions d'avant restent dans le journal, mais ne comptent plus une fois réparées ou vérifiées depuis.
function Test-CbsCorrupt([string]$Text) {
    $start = [Math]::Max($Text.LastIndexOf('[SR] Beginning Verify'), $Text.LastIndexOf('Checking System Update Readiness'))
    if ($start -ge 0) { $Text = $Text.Substring($start) }
    if ($Text -match 'Cannot repair member file') { return $true }
    ($Text -match 'corrupt(ion)? (detected|found)|CSI Payload Corrupt') -and $Text -notmatch 'Repaired file|Successfully repaired|Repair complete|\(Fixed\)'
}
function Test-SystemFilesCorrupt {
    $cbs = Join-Path $env:windir 'Logs\CBS\CBS.log'
    try {
        $fs = [IO.File]::Open($cbs, 'Open', 'Read', 'ReadWrite')
        try { $len = [int][Math]::Min($fs.Length, 8MB); [void]$fs.Seek(-$len, 'End'); $buf = New-Object byte[] $len; [void]$fs.Read($buf, 0, $len) } finally { $fs.Dispose() }
        Test-CbsCorrupt ([Text.Encoding]::UTF8.GetString($buf))
    }
    catch { $null }
}

# Certificats personnels (avec clé privée) expirés depuis moins de 6 mois ou expirant dans 30 jours.
function Get-ExpiringCertificates([datetime]$Now = (Get-Date)) {
    # Ni auto-signés (EFS, Office), ni déjà renouvelés (même sujet, valable au-delà de 30 jours).
    $certs = @(Get-ChildItem Cert:\CurrentUser\My -ErrorAction SilentlyContinue | Where-Object { $_.HasPrivateKey -and $_.Subject -ne $_.Issuer })
    @($certs | Where-Object { $c = $_; $c.NotAfter -lt $Now.AddDays(30) -and $c.NotAfter -gt $Now.AddDays(-180) -and -not @($certs | Where-Object { $_.Subject -eq $c.Subject -and $_.NotAfter -ge $Now.AddDays(30) }).Count } |
        ForEach-Object { '{0} ({1} le {2:dd/MM/yyyy})' -f (($_.Subject -replace '^CN=', '' -split ',')[0]), $(if ($_.NotAfter -lt $Now) { 'expiré' } else { 'expire' }), $_.NotAfter })
}

function Get-DiagSystem {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Solution)
        $r = New-DiagRow $Label $State $Detail $(if ($State -ne 'ok') { $Fix })
        if ($State -ne 'ok' -and $Solution) { $r | Add-Member NoteProperty Solution $Solution }
        [void]$rows.Add($r) }
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $apps = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName | ForEach-Object { "$($_.DisplayName)".Trim() })
    $fh = Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\FileHistory\Configuration\Config1.xml')
    $b = Get-BackupState ([Environment]::GetFolderPath('MyDocuments')) $apps $fh (Get-BackupSoftwarePatterns)
    & $add 'Sauvegarde des documents' $b.State $b.Detail 'BackupOpen' $b.Solution
    if ($IsAdmin) {
        $rp = Get-RestoreState @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { [Management.ManagementDateTimeConverter]::ToDateTime($_.CreationTime) })
        & $add 'Points de restauration' $rp.State $rp.Detail 'RestoreEnable' "activer la protection du système sur $env:SystemDrive et créer un point de restauration maintenant"
    }
    else { & $add 'Points de restauration' 'ok' 'Lisibles en administrateur seulement' }
    $ws = Get-Service WSearch -ErrorAction SilentlyContinue
    if (-not $ws) { & $add 'Recherche Windows' 'ok' 'Service absent (édition sans indexation)' }
    elseif ("$($ws.Status)" -ne 'Running') { & $add 'Recherche Windows' 'warn' "Service $(if ("$($ws.StartType)" -eq 'Disabled') { 'désactivé' } else { 'arrêté' }) : recherche de fichiers et d'Outlook lente ou incomplète" 'SearchStart' 'remettre en route la Recherche Windows (démarrage automatique)' }
    else { & $add 'Recherche Windows' 'ok' 'Service démarré' }
    if (@(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Bluetooth'" -Property Name -ErrorAction SilentlyContinue).Count) {
        $bs = Get-Service bthserv -ErrorAction SilentlyContinue
        if ($bs -and "$($bs.Status)" -ne 'Running') { & $add 'Bluetooth' 'warn' 'Service Bluetooth arrêté : casques, souris et claviers sans fil ne se connectent plus' 'BluetoothStart' 'démarrer le service Bluetooth' }
        else { & $add 'Bluetooth' 'ok' 'Service démarré' }
    }
    $broken = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Status -and "$($_.Status)" -ne 'Ok' } | ForEach-Object Name)
    if ($broken.Count) { & $add 'Applications du Microsoft Store' 'warn' "$($broken.Count) application(s) abîmée(s) : $(($broken | Select-Object -First 3) -join ', ')" 'AppsOpen' 'Paramètres › Applications › l''application › Options avancées › Réparer, puis Réinitialiser si besoin ; sinon la réinstaller depuis le Store' }
    else { & $add 'Applications du Microsoft Store' 'ok' 'Aucune application abîmée' }
    $certs = @(Get-ExpiringCertificates)
    if ($certs.Count) { & $add 'Certificats personnels' 'warn' ($certs -join ' · ') $null 'faire renouveler ces certificats (VPN, messagerie, signature, logiciel métier) par leur fournisseur ou l''administrateur' }
    else { & $add 'Certificats personnels' 'ok' 'Aucun certificat expiré ou bientôt expiré' }
    $corrupt = Test-SystemFilesCorrupt
    if ($null -eq $corrupt) { & $add 'Fichiers système' 'ok' 'Journal de vérification lisible en administrateur seulement' }
    elseif ($corrupt) { & $add 'Fichiers système' 'err' 'Fichiers système abîmés signalés par la dernière vérification de Windows' 'SystemRepair' 'lancer la réparation système (DISM puis SFC), puis redémarrer' }
    else { & $add 'Fichiers système' 'ok' 'Aucune corruption signalée par la dernière vérification' }
    $rows
}
#endregion
