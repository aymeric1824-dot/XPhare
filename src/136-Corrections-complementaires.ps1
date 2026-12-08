#region Corrections complémentaires : un bouton pour chaque point signalé
# Les analyses qui ne proposent pas de correction pour un point reçoivent ici la plus adaptée : correction réelle
# quand Windows le permet (contrôle de compte, alimentation, veille, optimisation du disque…), sinon l'outil exact
# où agir (TPM, certificats, rapport de batterie…). Appliqué seulement aux points restés sans correction.

$DiagFixes.UacOn = @{ Label = 'Réactiver le contrôle de compte'; Help = 'Réactive le contrôle de compte d''utilisateur (UAC) au niveau par défaut. Redémarrage nécessaire.'
    Admin = "Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -Value 1 -Type DWord; Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name ConsentPromptBehaviorAdmin -Value 5 -Type DWord; Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name PromptOnSecureDesktop -Value 1 -Type DWord"
    Backup = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System|EnableLUA', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System|ConsentPromptBehaviorAdmin', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System|PromptOnSecureDesktop')
    AskReboot = 'Le contrôle de compte ne revient qu''après un redémarrage.' }
$DiagFixes.PowerBalanced = @{ Label = 'Rétablir l''alimentation normale'; Help = 'Mode d''alimentation « Utilisation normale » et processeur autorisé à 100 % (secteur et batterie) : supprime le bridage par les réglages'
    Admin = 'powercfg.exe /setactive SCHEME_BALANCED; foreach ($m in ''/setacvalueindex'', ''/setdcvalueindex'') { powercfg.exe $m SCHEME_BALANCED SUB_PROCESSOR PROCTHROTTLEMAX 100; powercfg.exe $m SCHEME_BALANCED SUB_PROCESSOR PROCTHROTTLEMIN 5 }; powercfg.exe /setactive SCHEME_BALANCED; Write-Host ''Mode Utilisation normale, processeur jusqu''''à 100 %''' }
$DiagFixes.WakeTimersOff = @{ Label = 'Couper les réveils automatiques'; Help = 'Interdit les minuteurs de réveil (tâches planifiées, mises à jour) qui sortent le PC de veille ; la souris et le clavier réveillent toujours le PC'
    Admin = 'foreach ($m in ''/setacvalueindex'', ''/setdcvalueindex'') { powercfg.exe $m SCHEME_CURRENT SUB_SLEEP RTCWAKE 0 }; powercfg.exe /setactive SCHEME_CURRENT; Write-Host ''Minuteurs de réveil coupés''' }
$DiagFixes.DiskOptimize = @{ Label = 'Optimiser le disque C:'; Help = 'Lance l''optimisation adaptée au disque (TRIM pour un SSD, défragmentation pour un disque dur)'
    Admin = 'Optimize-Volume -DriveLetter $env:SystemDrive[0] -Verbose 4>&1 | ForEach-Object { Write-Host "$_" }; Write-Host ''Optimisation terminée''' }
$DiagFixes.BatteryReport = @{ Label = 'Rapport de batterie'; Help = 'Crée et ouvre le rapport de batterie de Windows (capacité d''origine, capacité actuelle, usure)'; NoJournal = $true
    User = { $f = Join-Path $LogDir ('Batterie_{0:yyyyMMdd_HHmmss}.html' -f (Get-Date)); & powercfg.exe /batteryreport /output $f | Out-Null; if (-not (Test-Path -LiteralPath $f)) { throw 'rapport non créé (pas de batterie ?)' }; Get-ChildItem -LiteralPath $LogDir -Filter 'Batterie_*.html' | Sort-Object Name -Descending | Select-Object -Skip 5 | Remove-Item -Force -ErrorAction SilentlyContinue; if (-not $script:TroubleQuiet -and -not $SelfTest) { Start-Process $f }; 'Rapport de batterie ouvert' } }
$DiagFixes.ReliabilityOpen = @{ Label = 'Ouvrir l''historique de fiabilité'; Help = 'Ouvre l''historique de fiabilité de Windows (jour par jour : plantages, installations)'; NoJournal = $true; User = { Start-Process perfmon.exe '/rel'; 'Historique de fiabilité ouvert' } }
$DiagFixes.CertOpen = @{ Label = 'Ouvrir les certificats'; Help = 'Ouvre les certificats personnels : supprimer ceux qui sont expirés, ou demander le renouvellement à l''émetteur'; NoJournal = $true; User = { Start-Process certmgr.msc; 'Certificats personnels ouverts' } }
$DiagFixes.TpmOpen = @{ Label = 'Ouvrir la gestion du TPM'; Help = 'Ouvre la gestion de la puce de sécurité (état, préparation) ; absente : l''activer dans le BIOS (fTPM ou PTT)'; NoJournal = $true; User = { Start-Process tpm.msc; 'Gestion du TPM ouverte' } }
$DiagFixes.FirmwareOpen = @{ Label = 'Redémarrer dans le BIOS'; Help = 'Redémarre directement dans les réglages du BIOS / UEFI (démarrage sécurisé, TPM, virtualisation)'
    Admin = 'shutdown.exe /r /fw /t 30 /c ''Redémarrage dans le BIOS demandé depuis XPhare''; if ($LASTEXITCODE) { throw ''ce PC ne permet pas de redémarrer directement dans le BIOS : touche Suppr, F2 ou F10 au démarrage'' }'
    Restarts = $true
    Confirm = "Le poste redémarre dans 30 secondes, directement dans le BIOS.`nEnregistrer le travail en cours.`n(Annulable avec la commande shutdown /a.)" }
$DiagFixes.DefenderOpen = @{ Label = 'Ouvrir Sécurité Windows'; Help = 'Ouvre la protection contre les virus (menaces, exclusions, historique)'; NoJournal = $true; User = { Start-Process 'windowsdefender://threat'; 'Sécurité Windows ouvert' } }
$DiagFixes.UsersOpen = @{ Label = 'Ouvrir les comptes du poste'; Help = 'Ouvre la gestion des comptes : retirer les droits d''administrateur aux comptes qui n''en ont pas besoin'; NoJournal = $true; User = { Start-Process netplwiz.exe; 'Comptes du poste ouverts' } }
$DiagFixes.CredOpen = @{ Label = 'Ouvrir les identifiants'; Help = 'Ouvre le Gestionnaire d''identification : supprimer les identifiants qui gardent un ancien mot de passe'; NoJournal = $true; User = { Start-Process control.exe '/name Microsoft.CredentialManager'; 'Gestionnaire d''identification ouvert' } }
$DiagFixes.PrintersOpen = @{ Label = 'Ouvrir les imprimantes'; Help = 'Ouvre Paramètres › Imprimantes (file d''attente, imprimante par défaut, page de test)'; NoJournal = $true; User = { Start-Process 'ms-settings:printers'; 'Imprimantes ouvertes' } }
$DiagFixes.RdpOpen = @{ Label = 'Ouvrir le Bureau à distance'; Help = 'Ouvre Paramètres › Bureau à distance (activer ou couper l''accès à ce PC)'; NoJournal = $true; User = { Start-Process 'ms-settings:remotedesktop'; 'Paramètres du Bureau à distance ouverts' } }
$DiagFixes.VpnOpen = @{ Label = 'Ouvrir les VPN'; Help = 'Ouvre Paramètres › VPN'; NoJournal = $true; User = { Start-Process 'ms-settings:network-vpn'; 'Paramètres VPN ouverts' } }
$DiagFixes.WifiOpen = @{ Label = 'Ouvrir le Wi-Fi'; Help = 'Ouvre Paramètres › Wi-Fi (réseaux connus, réseau à oublier puis rejoindre)'; NoJournal = $true; User = { Start-Process 'ms-settings:network-wifi'; 'Paramètres Wi-Fi ouverts' } }
$DiagFixes.TaskMgrOpen = @{ Label = 'Ouvrir le Gestionnaire des tâches'; Help = 'Ouvre le Gestionnaire des tâches pour voir ce qui occupe ou fait chauffer le processeur'; NoJournal = $true; User = { Start-Process taskmgr.exe; 'Gestionnaire des tâches ouvert' } }
$DiagFixes.NetDrivesOpen = @{ Label = 'Ouvrir Ce PC'; Help = 'Ouvre Ce PC pour reconnecter ou supprimer les lecteurs réseau qui ne répondent plus'; NoJournal = $true; User = { Start-Process explorer.exe 'shell:MyComputerFolder'; 'Ce PC ouvert' } }
$DiagFixes.M365Open = @{ Label = 'Ouvrir le compte Microsoft 365'; Help = 'Ouvre la page du compte Microsoft 365 (abonnement, licences, installations)'; NoJournal = $true; User = { Start-Process 'https://portal.office.com/account'; 'Compte Microsoft 365 ouvert' } }

# Point sans correction → correction la plus adaptée (premier motif du libellé qui correspond).
$FallbackFixes = @(
    @{ Match = 'contrôle de compte|UAC'; Fix = 'UacOn' }
    @{ Match = 'Pare-feu Windows'; Fix = 'Firewall' }
    @{ Match = 'Démarrage sécurisé|Secure Boot'; Fix = 'FirmwareOpen' }
    @{ Match = 'Puce de sécurité|TPM'; Fix = 'TpmOpen' }
    @{ Match = 'BitLocker'; Fix = 'BitLockerOpen' }
    @{ Match = 'Exclusions de Microsoft Defender'; Fix = 'DefenderOpen' }
    @{ Match = 'Menaces détectées'; Fix = 'DefenderScan' }
    @{ Match = 'Administrateurs du poste'; Fix = 'UsersOpen' }
    @{ Match = 'Lancements automatiques|Durée du démarrage'; Fix = 'StartupManage' }
    @{ Match = '^Bureau à distance$|Sessions reçues'; Fix = 'RdpOpen' }
    @{ Match = 'Certificats'; Fix = 'CertOpen' }
    @{ Match = 'Fréquence permise du processeur|Bridage du processeur'; Fix = 'PowerBalanced' }
    @{ Match = 'Processeur, maintenant|Température'; Fix = 'TaskMgrOpen' }
    @{ Match = 'Répartition de la mémoire|Mémoire installée insuffisante'; Fix = 'MemFree' }
    @{ Match = 'Vitesse du disque'; Fix = 'DiskOptimize' }
    @{ Match = 'Veille et réveils'; Fix = 'WakeTimersOff' }
    @{ Match = 'Batterie'; Fix = 'BatteryReport' }
    @{ Match = 'Station d''accueil et USB'; Fix = 'UsbSuspendOff' }
    @{ Match = 'Mémoire \(barrettes\)|Test de la mémoire'; Fix = 'MemTest' }
    @{ Match = 'Carte graphique|Pilote graphique|Écrans bleus|Erreurs matérielles|WHEA'; Fix = 'DriverUpdate' }
    @{ Match = '^Disque$'; Fix = 'DiskScan' }
    @{ Match = 'Indice de fiabilité|arrêts brutaux|bouton marche'; Fix = 'ReliabilityOpen' }
    @{ Match = 'redémarré par un logiciel'; Fix = 'WuNoAutoReboot' }
    @{ Match = 'Mises à jour en échec'; Fix = 'WuReset' }
    @{ Match = 'Dernière recherche et installation|Réglages de Windows Update'; Fix = 'WuOpen' }
    @{ Match = 'Identifiants enregistrés|^Compte [^ ]+\\'; Fix = 'CredOpen' }   # compte DOMAINE\nom, pas « Compte du service refusé »
    @{ Match = 'Stratégies de groupe|Erreurs de stratégies'; Fix = 'GpUpdate' }
    @{ Match = 'Contrôleur de domaine|^Domaine$'; Fix = 'SecureChannel' }
    @{ Match = 'Profil utilisateur'; Fix = 'ProfilePerms' }
    @{ Match = 'Profils Outlook|^Outlook$'; Fix = 'OutlookProfile' }
    @{ Match = 'Licence Microsoft 365'; Fix = 'M365Open' }
    @{ Match = 'Caméra'; Fix = 'CamAllow' }
    @{ Match = 'Son et micro'; Fix = 'Audiosrv' }
    @{ Match = 'Imprimantes|par défaut'; Fix = 'PrintersOpen' }
    @{ Match = 'Décrochages Wi-Fi|Connexion Wi-Fi'; Fix = 'NetPower' }
    @{ Match = 'Réseaux Wi-Fi voisins'; Fix = 'WifiOpen' }
    @{ Match = 'VPN et réseau local'; Fix = 'VpnOpen' }
    @{ Match = 'Proxy et VPN'; Fix = 'ProxyReset' }
    @{ Match = 'Connexions sécurisées \(HTTPS\)'; Fix = 'StrongCrypto' }
    @{ Match = 'Lecteurs réseau'; Fix = 'NetDrivesOpen' }
    @{ Match = 'Passerelle|Connexion filaire|Accès à Internet|Chemin vers Internet'; Fix = 'DnsRenew' }
    @{ Match = 'Taille des paquets|Latence pendant|Débit Internet|Teams'; Fix = 'NetReportOpen' }
    @{ Match = 'sessions fermées par le serveur|connexion impossible|erreurs de sécurité ou de licence|raison non documentée'; Fix = 'RdpNoUdp' }
)

# Correction de secours d'un point resté sans correction (rien si le point est à faire à la main ou déjà pourvu).
function Set-FallbackFix($Row) {
    if ($Row.State -eq 'ok' -or $Row.Fix) { return }
    if ($Row.PSObject.Properties['Manual'] -and $Row.Manual -and "$($Row.Label)" -notmatch 'Mémoire installée insuffisante') { return }
    $hit = @($FallbackFixes | Where-Object { "$($Row.Label)" -match "(?i)$($_.Match)" -and $DiagFixes.Contains($_.Fix) } | Select-Object -First 1)
    if (-not $hit.Count) { return }
    $f = $DiagFixes[$hit[0].Fix]
    if ($f.NeedsArg -and -not ($Row.PSObject.Properties['FixArg'] -and $Row.FixArg)) { return }
    $Row.Fix = $hit[0].Fix
}
#endregion
