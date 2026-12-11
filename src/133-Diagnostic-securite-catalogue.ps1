function Get-DiagSecurity {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }

    $names = @{ Domain = 'domaine'; Private = 'privé'; Public = 'public' }
    $fw = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue)
    $off = @($fw | Where-Object { "$($_.Enabled)" -eq 'False' } | ForEach-Object { $names["$($_.Name)"] })
    if (-not $fw.Count) { & $add 'Pare-feu Windows' 'warn' 'État illisible' }
    elseif ($off.Count) { & $add 'Pare-feu Windows' 'err' "Désactivé sur le réseau $($off -join ', ')" 'Firewall' }
    else { & $add 'Pare-feu Windows' 'ok' 'Actif sur les réseaux domaine, privé et public' }

    $sb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction SilentlyContinue).UEFISecureBootEnabled
    & $add 'Démarrage sécurisé (Secure Boot)' $(if ($sb -eq 1) { 'ok' } else { 'warn' }) $(
        if ($sb -eq 1) { 'Activé' } elseif ($sb -eq 0) { "Désactivé dans le BIOS$(if (-not $IsServer) { ' · requis par Windows 11' })" } else { 'Non pris en charge : BIOS en mode hérité (Legacy/CSM)' })

    $tpm = @(Get-PnpDevice -Class SecurityDevices -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'TPM|Trusted|plateforme' })
    & $add 'Puce de sécurité (TPM)' $(if ($tpm | Where-Object FriendlyName -match '2\.0') { 'ok' } else { 'warn' }) $(
        if (-not $tpm.Count) { "Aucun TPM visible : désactivé dans le BIOS (PTT / fTPM) ? Requis par $(if ($IsServer) { 'BitLocker' } else { 'Windows 11 et BitLocker' })" }
        elseif ($tpm | Where-Object FriendlyName -match '2\.0') { ($tpm | ForEach-Object FriendlyName) -join ', ' }
        else { "$(($tpm | ForEach-Object FriendlyName) -join ', ') · version 1.2 insuffisante pour Windows 11" })

    # Administrateurs du poste. Membres lus par ADSI : Get-LocalGroupMember échoue sur un membre orphelin ou Entra ID.
    try {
        $grp = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value.Split('\')[1]
        $members = foreach ($m in @(([ADSI]"WinNT://$env:COMPUTERNAME/$grp,group").Invoke('Members'))) {
            $get = { param($n) $m.GetType().InvokeMember($n, 'GetProperty', $null, $m, $null) }
            $sid = try { (New-Object Security.Principal.SecurityIdentifier ([byte[]](& $get 'objectSid')), 0).Value } catch { '' }
            $path = "$(& $get 'ADsPath')" -replace '^WinNT://', ''
            $parts = $path.Split('/')
            [pscustomobject]@{ Name = $(if ($parts.Count -ge 2) { "$($parts[-2])\$($parts[-1])" } else { $path }); Group = "$(& $get 'Class')" -eq 'Group'; Builtin = $sid -match '-500$'; Sid = $sid }
        }
        $people = @($members | Where-Object { -not $_.Group -and -not $_.Builtin })
        # Groupe qui rend administrateurs tous les utilisateurs : Utilisateurs du domaine, Utilisateurs authentifiés, Tout le monde, Utilisateurs.
        $everyone = @($members | Where-Object { $_.Sid -match '-513$' -or $_.Sid -in 'S-1-5-11', 'S-1-1-0', 'S-1-5-32-545', 'S-1-5-4' } | ForEach-Object { $_.Name })
        $builtin = Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { "$($_.SID)" -match '-500$' }
        $list = ($members | ForEach-Object { $_.Name }) -join ', '
        $state = if ($everyone.Count) { 'err' } elseif ($people.Count -ge 2 -or $builtin.Enabled) { 'warn' } else { 'ok' }
        & $add 'Administrateurs du poste' $state ("$list$(if ($everyone.Count) { " · $($everyone -join ', ') : tous ces utilisateurs sont administrateurs du poste" })$(if ($people.Count -ge 2) { ' · plusieurs comptes administrateurs : vérifier qu''ils sont tous nécessaires' })$(if ($builtin.Enabled) { " · compte « $($builtin.Name) » intégré activé" })")
    }
    catch { & $add 'Administrateurs du poste' 'warn' "Liste illisible : $($_.Exception.Message)" }

    $lsp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' -ErrorAction SilentlyContinue
    $server = (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\srv') -and $lsp.SMB1 -ne 0
    $client = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10' -ErrorAction SilentlyContinue).Start
    $smb1 = $server -or ($null -ne $client -and $client -ne 4)
    & $add 'Protocole SMBv1' $(if ($smb1) { 'err' } else { 'ok' }) $(
        if ($smb1) { "Actif$(if ($server) { ' (partage)' })$(if ($null -ne $client -and $client -ne 4) { ' (accès aux partages)' }) : obsolète et exploité par les rançongiciels · à couper sauf vieux NAS ou copieur qui en dépend" } else { 'Désactivé' }) $(if ($smb1) { 'SMB1' })

    $ts = Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue
    $nla = (Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -ErrorAction SilentlyContinue).UserAuthentication
    if ($ts.fDenyTSConnections -eq 0) { & $add 'Bureau à distance' $(if ($nla -eq 0) { 'warn' } else { 'ok' }) $(if ($nla -eq 0) { 'Activé sans authentification réseau (NLA) : moins sûr' } else { 'Activé, avec authentification réseau (NLA)' }) }
    else { & $add 'Bureau à distance' 'ok' 'Désactivé' }

    $uac = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue
    & $add "Contrôle de compte d'utilisateur (UAC)" $(if ($uac.EnableLUA -eq 0) { 'err' } elseif ($uac.ConsentPromptBehaviorAdmin -eq 0) { 'warn' } else { 'ok' }) $(
        if ($uac.EnableLUA -eq 0) { 'Désactivé : tout programme lancé a les pleins droits' } elseif ($uac.ConsentPromptBehaviorAdmin -eq 0) { 'Aucune confirmation demandée aux administrateurs' } else { 'Actif' })

    if ($IsAdmin) {
        try {
            $mp = Get-MpPreference -ErrorAction Stop
            $ex = @(@($mp.ExclusionPath) + @($mp.ExclusionProcess) + @($mp.ExclusionExtension | ForEach-Object { "*.$_" }) | Where-Object { $_ })
            $risky = @($ex | Where-Object { $_ -match '^[A-Za-z]:\\?$|\\Users\\?$|\\Temp|Downloads|Téléchargements|^\*\.(exe|dll|ps1|bat|cmd|js|vbs)$' })
            & $add 'Exclusions de Microsoft Defender' $(if ($risky.Count) { 'err' } elseif ($ex.Count) { 'warn' } else { 'ok' }) $(
                if ($ex.Count) { "$($ex -join ', ')$(if ($risky.Count) { ' · exclusion trop large : ce qui y est déposé n''est plus analysé' })" } else { 'Aucune' })
        }
        catch { & $add 'Exclusions de Microsoft Defender' 'ok' 'Defender non utilisé (autre antivirus)' }
    }
    else { & $add 'Exclusions de Microsoft Defender' 'warn' 'Lisibles en administrateur seulement' }

    # Analyses et menaces de Microsoft Defender.
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $last = @($mp.QuickScanEndTime, $mp.FullScanEndTime) | Where-Object { $_ -and $_.Year -gt 2000 } | Sort-Object -Descending | Select-Object -First 1
        $days = if ($last) { ((Get-Date) - $last).TotalDays } else { 999 }
        # Defender se met de lui-même en pause quand un autre antivirus protège le poste : ce n'est pas un problème.
        $other = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue |
            Where-Object { $_.displayName -notmatch 'Defender' -and (($_.productState -shr 12) -band 0xF) -eq 1 } | ForEach-Object displayName | Sort-Object -Unique)
        if ($other.Count -or "$($mp.AMRunningMode)" -match 'Passi') {
            & $add 'Analyses Microsoft Defender' 'ok' "En pause : $(if ($other.Count) { $other -join ', ' } else { 'un autre antivirus' }) protège le poste (normal)"
        }
        else {
            & $add 'Analyses Microsoft Defender' $(if (-not $mp.RealTimeProtectionEnabled) { 'err' } elseif ($days -gt 14) { 'warn' } else { 'ok' }) (
                "$(if ($last) { 'dernière analyse le {0:dd/MM/yyyy}' -f $last } else { 'aucune analyse' }) · signatures de $($mp.AntivirusSignatureAge) jour(s) · protection en temps réel $(if ($mp.RealTimeProtectionEnabled) { 'active' } else { 'DÉSACTIVÉE' })") 'DefenderScan'
        }
        if ($IsAdmin) {
            $det = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-30) })
            if ($det.Count) {
                $names = @{}; foreach ($t in Get-MpThreat -ErrorAction SilentlyContinue) { $names[[int64]$t.ThreatID] = $t.ThreatName }
                $active = @($det | Where-Object { $_.ActionSuccess -ne $true })
                & $add 'Menaces détectées · 30 jours' $(if ($active.Count) { 'err' } else { 'warn' }) (
                    "$($det.Count) détection(s) : $(($det | ForEach-Object { $names[[int64]$_.ThreatID] } | Where-Object { $_ } | Sort-Object -Unique) -join ', ')$(if ($active.Count) { " · $($active.Count) non traitée(s) : lancer une analyse complète" } else { ' · toutes traitées' })")
            }
            else { & $add 'Menaces détectées · 30 jours' 'ok' 'Aucune' }
        }
    }
    catch {
        # Defender retiré ou remplacé par un autre antivirus : normal. Service actif mais muet : à vérifier.
        $on = "$((Get-Service WinDefend -ErrorAction SilentlyContinue).Status)" -eq 'Running'
        & $add 'Analyses Microsoft Defender' $(if ($on) { 'warn' } else { 'ok' }) $(if ($on) { "État illisible alors que le service tourne : $($_.Exception.Message)" } else { 'Microsoft Defender inactif sur ce poste : rien à lire (antivirus vérifié plus haut)' })
    }

    # Lancements automatiques suspects : depuis un dossier temporaire ou public, sans signature valide, ou par un interpréteur de script.
    $sus = New-Object System.Collections.ArrayList
    $check = {
        param($Where, $Cmd)
        $c = [Environment]::ExpandEnvironmentVariables("$Cmd").Trim()
        if (-not $c) { return }
        $exe = if ($c -match '^"([^"]+)"') { $Matches[1] } elseif ($c -match '^(.+?\.(exe|bat|cmd|vbs|js|ps1|scr|com))(\s|$)') { $Matches[1] } else { ($c -split '\s')[0] }
        $script = $c -match '(?i)(\s-e(nc(odedcommand)?)?\s|frombase64|mshta|wscript|cscript|regsvr32\s.*(http|scrobj)|bitsadmin|rundll32\s.*(javascript|http))'
        $odd = $exe -match '(?i)\\Temp\\|\\Users\\Public\\|\\AppData\\Roaming\\[^\\]+$|\\ProgramData\\[^\\]+$'
        if (-not ($script -or $odd)) { return }
        $sig = if ($exe -and (Test-Path -LiteralPath $exe)) { "$((Get-AuthenticodeSignature -LiteralPath $exe -ErrorAction SilentlyContinue).Status)" }
        if ($script -or $sig -ne 'Valid') { [void]$sus.Add("$Where : $c") }
    }
    $seen = 0
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
                    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
        $v = Get-ItemProperty $k -ErrorAction SilentlyContinue
        if ($v) { foreach ($p in $v.PSObject.Properties | Where-Object { $_.Name -notin 'PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider' }) { $seen++; & $check "démarrage $($p.Name)" $p.Value } }
    }
    $wshell = New-Object -ComObject WScript.Shell
    foreach ($dir in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) {
        foreach ($l in Get-ChildItem -LiteralPath $dir -Filter *.lnk -File -ErrorAction SilentlyContinue) { $seen++; $s = $wshell.CreateShortcut($l.FullName); & $check "dossier Démarrage $($l.BaseName)" "`"$($s.TargetPath)`" $($s.Arguments)" }
    }
    foreach ($t in Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { "$($_.State)" -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' }) {
        foreach ($a in $t.Actions | Where-Object Execute) { $seen++; & $check "tâche $($t.TaskName)" "`"$($a.Execute)`" $($a.Arguments)" }
    }
    & $add 'Lancements automatiques' $(if ($sus.Count) { 'err' } else { 'ok' }) $(
        if ($sus.Count) { "$($sus.Count) suspect(s) sur $seen : $(($sus | Select-Object -First 5) -join ' · ') · vérifier avec l'antivirus ou Autoruns avant de supprimer" } else { "$seen programme(s) et tâche(s) vérifié(s) : rien de suspect" })

    # Navigateurs : moteur de recherche, page d'accueil ou extensions imposés par une stratégie (détournement fréquent).
    $forced = @(foreach ($root in 'HKLM:\SOFTWARE\Policies', 'HKCU:\Software\Policies') {
        foreach ($b in @(@('Google\Chrome', 'Chrome'), @('Microsoft\Edge', 'Edge'))) {
            $v = Get-ItemProperty "$root\$($b[0])" -ErrorAction SilentlyContinue
            if ($v.DefaultSearchProviderSearchURL) { "$($b[1]) : moteur de recherche imposé ($($v.DefaultSearchProviderSearchURL))" }
            if ($v.HomepageLocation) { "$($b[1]) : page d'accueil imposée ($($v.HomepageLocation))" }
            $f = Get-ItemProperty "$root\$($b[0])\ExtensionInstallForcelist" -ErrorAction SilentlyContinue
            if ($f) { "$($b[1]) : extension(s) imposée(s) $((@($f.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { "$($_.Value)".Split(';')[0] })) -join ', ')" }
        }
    })
    & $add 'Navigateurs imposés par stratégie' $(if ($forced.Count) { 'warn' } else { 'ok' }) $(
        if ($forced.Count) { ($forced -join ' · ') + ' · normal si posé par le client ou le prestataire, sinon détournement à supprimer' } else { 'Aucun moteur de recherche, page d''accueil ni extension imposés' })

    # Clé de récupération BitLocker : présente, et sauvegardée dans l'annuaire (AD ou Entra ID) d'après le journal BitLocker.
    if ($IsAdmin) {
        $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction SilentlyContinue
        if ($bl -and "$($bl.ProtectionStatus)" -eq 'On') {
            $hasKey = [bool]($bl.KeyProtector | Where-Object { "$($_.KeyProtectorType)" -eq 'RecoveryPassword' })
            $backup = @(Get-DiagEvents 'Microsoft-Windows-BitLocker/BitLocker Management' -Days 3650 | Where-Object { $_.Message -match '(?i)(Azure|Entra|Active Directory|AD DS)' -and $_.Level -eq 4 }) | Select-Object -First 1
            & $add 'Clé de récupération BitLocker' $(if (-not $hasKey) { 'err' } elseif (-not $backup) { 'warn' } else { 'ok' }) $(
                if (-not $hasKey) { 'Aucune clé de récupération : en cas de changement de carte mère ou de BIOS, les données seront perdues' }
                elseif ($backup) { 'Présente, sauvegardée dans l''annuaire le {0:dd/MM/yyyy}' -f $backup.TimeCreated }
                else { 'Présente, mais aucune sauvegarde dans l''AD ou Entra ID trouvée : la noter dans le dossier du client' })
        }
    }

    # Chiffrement des connexions : TLS 1.2 coupé, anciens logiciels .NET limités aux vieux protocoles, mise à jour des
    # certificats racine bloquée par stratégie (sites et logiciels refusés pour « certificat non approuvé »).
    $t12 = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\TLS 1.2\Client' -ErrorAction SilentlyContinue
    $tlsOff = $t12 -and ($t12.Enabled -eq 0 -or $t12.DisabledByDefault -eq 1)
    $strong = @('HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319' | Where-Object { (Get-ItemProperty $_ -ErrorAction SilentlyContinue).SchUseStrongCrypto -eq 1 }).Count -eq 2
    $rootOff = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\SystemCertificates\AuthRoot' -ErrorAction SilentlyContinue).DisableRootAutoUpdate -eq 1
    $expired = @(Get-ChildItem Cert:\LocalMachine\Root -ErrorAction SilentlyContinue | Where-Object { $_.NotAfter -lt (Get-Date) }).Count
    $parts = @()
    $parts += if ($tlsOff) { 'TLS 1.2 désactivé : la plupart des sites et services (Microsoft 365, mises à jour) refusent la connexion' } else { 'TLS 1.2 actif' }
    $parts += if ($strong) { 'logiciels .NET anciens : TLS 1.2 forcé' } else { 'logiciels .NET anciens : TLS 1.2 non forcé (si un vieux logiciel métier ne se connecte plus : bouton)' }
    if ($rootOff) { $parts += 'mise à jour automatique des certificats racine bloquée par une stratégie : certificats récents refusés' }
    $parts += "$expired certificat(s) racine expiré(s) dans le magasin (sans effet)"
    & $add 'Chiffrement des connexions (TLS)' $(if ($tlsOff) { 'err' } elseif ($rootOff) { 'warn' } else { 'ok' }) ($parts -join ' · ') $(if ($tlsOff -or -not $strong) { 'StrongCrypto' })
    , $rows
}

# Corrections en un clic. Admin : script lancé en administrateur (Visible : fenêtre affichée, saisie d'un compte) ;
# User : dans l'outil, pour le compte de la session. Confirm : question posée avant.
$DiagFixes = [ordered]@{
    # Contrôle du poste (solutions connues, Get-PosteChecks).
    PnpRescan      = @{ Label = 'Relancer la détection'; Help = 'Relance la détection des périphériques (comme « Rechercher les modifications sur le matériel »), puis le contrôle'; Admin = '& pnputil.exe /scan-devices | Out-Null' }
    Reboot         = @{ Label = 'Redémarrer'; Help = 'Redémarre le poste dans 30 secondes'
                        Restarts = $true   # seule et en dernier dans « Tout corriger » (pas pendant une autre correction)
                        User = { & shutdown.exe /r /t 30 /c 'Redémarrage demandé depuis XPhare'; if ($LASTEXITCODE) { throw "Redémarrage refusé par Windows (code $LASTEXITCODE)" }; 'Redémarrage dans 30 secondes' }
                        Confirm = "Le poste redémarre dans 30 secondes : enregistrer le travail en cours.`n(Annulable avec la commande shutdown /a.)" }
    ActivationTry  = @{ Label = 'Réessayer l''activation'; Help = 'Relance l''activation de Windows (clé du BIOS ou clé installée), connexion Internet nécessaire'; Admin = "& cscript.exe //nologo (Join-Path `$env:SystemRoot 'System32\slmgr.vbs') /ato | Out-Null" }
    DefenderUpdate = @{ Label = 'Mettre à jour les signatures'; Help = 'Télécharge les dernières signatures de Microsoft Defender'; Admin = 'Update-MpSignature -ErrorAction Stop' }
    BitLockerOpen  = @{ Label = 'Ouvrir BitLocker'; Help = 'Ouvre le panneau BitLocker (activation, sauvegarde de la clé de récupération)'; User = { Start-Process control.exe '/name Microsoft.BitLockerDriveEncryption'; 'Panneau BitLocker ouvert' } }
    StorageOpen    = @{ Label = 'Ouvrir Stockage'; Help = 'Ouvre Paramètres › Stockage (fichiers temporaires, applications volumineuses)'; User = { Start-Process 'ms-settings:storagesense'; 'Paramètres › Stockage ouvert' } }
    # Diagnostic : rapport de la surveillance du réseau (écrit à la fin, ouvert seulement par ce bouton).
    NetReportOpen  = @{ Label = 'Ouvrir le rapport'; Help = 'Ouvre le rapport détaillé de la surveillance du réseau dans le navigateur'; NoJournal = $true
                        User = { if ($script:NetReport -and (Test-Path -LiteralPath $script:NetReport)) { if (-not $script:TroubleQuiet) { Start-Process $script:NetReport }; 'Rapport ouvert' } else { throw 'Rapport introuvable (journaux supprimés ?)' } } }
    WuOpen         = @{ Label = 'Ouvrir Windows Update'; Help = 'Ouvre Paramètres › Windows Update'; User = { Start-Process 'ms-settings:windowsupdate'; 'Paramètres › Windows Update ouvert' } }
    Spooler       = @{ Label = 'Débloquer les impressions'; Help = 'Arrête le service d''impression, supprime les travaux en attente et le redémarre'
                       Admin = 'Stop-Service Spooler -Force; Remove-Item (Join-Path $env:SystemRoot ''System32\spool\PRINTERS\*'') -Force -ErrorAction SilentlyContinue; Start-Service Spooler'
                       Confirm = "Tous les travaux d'impression en attente seront supprimés (à relancer ensuite)." }
    SpoolerStart  = @{ Label = 'Démarrer le service'; Help = 'Démarre le service d''impression et le règle en démarrage automatique'; Admin = 'Set-Service Spooler -StartupType Automatic; Start-Service Spooler' }
    DnsRenew      = @{ Label = 'Renouveler IP et DNS'; Help = 'Vide le cache DNS et redemande une adresse au serveur DHCP (box)'; Admin = $DnsRenewScript }
    NetStack      = @{ Label = 'Réinitialiser le réseau'; Help = 'Réinitialise Winsock et TCP/IP. Redémarrage nécessaire.'; Admin = 'netsh.exe winsock reset | Out-Null; netsh.exe int ip reset | Out-Null'
                       Confirm = "Réinitialise la pile réseau de Windows (Winsock et TCP/IP).`nUne adresse IP fixe peut être perdue : la noter avant.`nRedémarrage nécessaire ensuite." }
    SecureChannel = @{ Label = 'Réparer la relation'; Help = 'Répare la relation d''approbation avec le domaine. Un compte du domaine autorisé est demandé.'; Visible = $true
                       Admin = "Write-Host 'Réparation de la relation avec le domaine.'; `$c = Get-Credential -Message 'Compte du domaine autorisé (ex. DOMAINE\administrateur)'; if (-not `$c) { throw 'Annulé' }; if (-not (Test-ComputerSecureChannel -Repair -Credential `$c)) { throw 'Réparation refusée par le domaine' }" }
    TimeSync      = @{ Label = 'Resynchroniser l''heure'; Help = 'Resynchronise l''horloge sur le serveur de temps (contrôleur du domaine)'; Admin = $SystemActions.TimeSync.Script }
    TeamsCache    = @{ Label = 'Vider le cache Teams'; Help = 'Ferme Teams et vide son cache. La connexion est conservée.'
                       Confirm = "Teams va être fermé, puis son cache vidé.`nLa connexion est conservée ; le lancement suivant est un peu plus long."
                       User = {
                           Get-SessionProcess ms-teams, Teams | Stop-Process -Force -ErrorAction SilentlyContinue
                           Start-Sleep -Seconds 2
                           foreach ($d in (Join-Path $env:LOCALAPPDATA 'Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams'), (Join-Path $env:APPDATA 'Microsoft\Teams')) {
                               if (Test-Path -LiteralPath $d) { Get-ChildItem -LiteralPath $d -Force | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
                           } } }
    CamAllow      = @{ Label = 'Autoriser la caméra'; Help = 'Rétablit l''accès à la caméra dans les paramètres de confidentialité'; User = { Set-PrivacyAllow 'webcam' } }
    MicAllow      = @{ Label = 'Autoriser le micro'; Help = 'Rétablit l''accès au micro dans les paramètres de confidentialité'; User = { Set-PrivacyAllow 'microphone' } }
    Audiosrv      = @{ Label = 'Redémarrer le son'; Help = 'Redémarre le service audio de Windows'; Admin = 'Set-Service Audiosrv -StartupType Automatic; Restart-Service Audiosrv -Force' }
    OneDriveStart = @{ Label = 'Lancer OneDrive'; Help = 'Relance OneDrive pour reprendre la synchronisation'
                       User = { $exe = @((Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive\OneDrive.exe'), (Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe')) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
                                if (-not $exe) { throw 'OneDrive.exe introuvable' }; Start-Process $exe '/background' } }
    NetPrivate    = @{ Label = 'Passer en Privé'; Help = 'Passe les réseaux « Public » en « Privé » : partages, imprimantes et NAS du réseau redeviennent visibles'
                       Admin = 'Get-NetConnectionProfile | Where-Object NetworkCategory -eq ''Public'' | Set-NetConnectionProfile -NetworkCategory Private'
                       Confirm = "À faire seulement sur un réseau de confiance (bureau, domicile du client), jamais sur un Wi-Fi public (hôtel, gare)." }
    HostsReset    = @{ Label = 'Remettre le fichier hosts'; Help = 'Remet le fichier hosts par défaut. L''ancien est gardé à côté (hosts.xphare-date.bak).'
                       Admin = $HostsResetScript
                       Confirm = "Les redirections du fichier hosts seront supprimées (copie de l'ancien fichier gardée à côté).`nUn logiciel métier qui en dépend peut devoir être reconfiguré." }
    NetPower      = @{ Label = 'Ne plus éteindre la carte'; Help = 'Empêche Windows d''éteindre les cartes réseau actives pour économiser l''énergie. Effet après redémarrage.'
                       Admin = '$k = ''HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}''; foreach ($a in Get-NetAdapter -Physical | Where-Object Status -eq ''Up'') { Get-ChildItem $k -ErrorAction SilentlyContinue | Where-Object { (Get-ItemProperty $_.PSPath -Name NetCfgInstanceId -ErrorAction SilentlyContinue).NetCfgInstanceId -eq $a.InterfaceGuid } | ForEach-Object { Set-ItemProperty $_.PSPath PnPCapabilities 24 -Type DWord } }' }
    WuReset       = @{ Label = 'Réinitialiser Windows Update'; Help = 'Arrête les services de mise à jour, met de côté le cache (SoftwareDistribution, catroot2) et relance les services'
                       Confirm = "Les services de mise à jour sont arrêtés, leur cache mis de côté (renommé), puis relancés.`nLes mises à jour seront téléchargées à nouveau ; l'historique affiché dans Windows est vidé."
                       Admin = @'
$svc = 'wuauserv', 'bits', 'cryptsvc', 'UsoSvc', 'msiserver'
foreach ($s in $svc) { Stop-Service $s -Force -ErrorAction SilentlyContinue }
$stamp = Get-Date -Format yyyyMMddHHmmss
foreach ($d in (Join-Path $env:SystemRoot 'SoftwareDistribution'), (Join-Path $env:SystemRoot 'System32\catroot2')) {
    if (Test-Path -LiteralPath $d) { Rename-Item -LiteralPath $d -NewName ((Split-Path $d -Leaf) + '.xphare-' + $stamp) }
}
foreach ($s in 'wuauserv', 'bits', 'UsoSvc') { $o = Get-Service $s -ErrorAction SilentlyContinue; if ($o -and "$($o.StartType)" -eq 'Disabled') { Set-Service $s -StartupType Manual } }
foreach ($s in 'cryptsvc', 'bits', 'wuauserv') { Start-Service $s -ErrorAction SilentlyContinue }
'@ }
    MemFree       = @{ Label = 'Libérer la mémoire'; Help = 'Liste les logiciels qui prennent le plus de mémoire, à cocher : fenêtres fermées proprement (le logiciel peut demander d''enregistrer), programmes d''arrière-plan arrêtés ; Windows et l''antivirus jamais proposés'; User = { Invoke-MemoryFree }; NoLearn = $true }
    LightTweaks   = @{ Label = 'Réglages légers de Windows'; Help = 'Coupe animations, transparence et applications du Store en arrière-plan pour le compte du client (moins de mémoire et de processeur) ; relancer remet les réglages d''avant'; User = { Invoke-LightTweaks } }
    StartupManage = @{ Label = 'Programmes au démarrage'; Help = 'Liste les programmes lancés à l''ouverture de session : décocher ceux à ne plus lancer (réversible, comme le Gestionnaire des tâches)'; User = { Show-StartupManager } }
    UsbSuspendOff = @{ Label = 'Couper la veille USB'; Help = 'Désactive la mise en veille sélective USB (secteur et batterie) du mode d''alimentation actif : les périphériques USB ne sont plus coupés pour économiser l''énergie'
                       Admin = '$s = ''2a737441-1930-4402-8d77-b2bebba308a3''; $v = ''48e6b7a6-50f5-4782-a5d4-53bb8f07e226''; & powercfg.exe /setacvalueindex SCHEME_CURRENT $s $v 0; & powercfg.exe /setdcvalueindex SCHEME_CURRENT $s $v 0; & powercfg.exe /setactive SCHEME_CURRENT' }
    DiskScan      = @{ Label = 'Vérifier le disque'; Help = 'Vérifie le système de fichiers de C: sans le bloquer (lecture seule). En cas d''erreur, la réparation est programmée au prochain redémarrage.'; Visible = $true
                       Admin = 'Write-Host "Vérification du disque $env:SystemDrive en lecture seule (quelques minutes)…"; $r = "$(Repair-Volume -DriveLetter $env:SystemDrive[0] -Scan -ErrorAction Stop)"; Write-Host "Résultat : $r"; if ($r -ne ''NoErrorsFound'') { Repair-Volume -DriveLetter $env:SystemDrive[0] -OfflineScanAndFix -ErrorAction Stop | Out-Null; throw "Erreurs trouvées ($r) : réparation programmée au prochain redémarrage" }' }
    ProxySync     = @{ Label = 'Aligner le proxy de Windows'; Help = 'Donne à Windows (WinHTTP) le proxy des navigateurs du compte administrateur'; Admin = '& netsh.exe winhttp import proxy source=ie | Out-Null'
                       Confirm = "Windows (Windows Update, winget, services) utilisera le même proxy que les navigateurs." }
    ProxyReset    = @{ Label = 'Remettre l''accès direct'; Help = 'Supprime le proxy de Windows (WinHTTP) : accès direct à Internet'; Admin = '& netsh.exe winhttp reset proxy | Out-Null'
                       Confirm = "Windows (Windows Update, winget, services) n'utilisera plus de proxy.`nÀ ne pas faire si le réseau du client impose un proxy pour sortir." }
    StrongCrypto  = @{ Label = 'Activer TLS 1.2 partout'; Help = 'Réactive TLS 1.2 et le fait utiliser aussi par les anciens logiciels .NET (logiciels métier qui ne se connectent plus)'
                       Admin = 'foreach ($k in ''HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319'', ''HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319'', ''HKLM:\SOFTWARE\Microsoft\.NETFramework\v2.0.50727'', ''HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v2.0.50727'') { if (Test-Path $k) { Set-ItemProperty $k SchUseStrongCrypto 1 -Type DWord; Set-ItemProperty $k SystemDefaultTlsVersions 1 -Type DWord } }; $c = ''HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\TLS 1.2\Client''; if (Test-Path $c) { Set-ItemProperty $c Enabled 1 -Type DWord; Set-ItemProperty $c DisabledByDefault 0 -Type DWord }'
                       Confirm = "TLS 1.2 sera actif pour Windows et forcé pour les anciens logiciels .NET.`nEffet au prochain lancement des logiciels (redémarrage conseillé)." }
    OutlookProfile = @{ Label = 'Nouveau profil Outlook'; Help = 'Ouvre Courrier : Afficher les profils › Ajouter, puis « Toujours utiliser ce profil »'; NoJournal = $true
                       User = { Start-Process control.exe 'mlcfg32.cpl'; 'Courrier ouvert : Afficher les profils › Ajouter, puis « Toujours utiliser ce profil »' } }
    BrowserCache  = @{ Label = 'Vider le cache des navigateurs'; Help = 'Ferme Chrome et Edge, puis vide leur cache (pages, scripts, images). Mots de passe, favoris, historique et connexions sont gardés.'
                       Confirm = "Chrome et Edge vont être fermés, puis leur cache vidé.`nMots de passe, favoris, historique et connexions aux sites sont gardés."
                       User = {
                           Get-SessionProcess chrome, msedge | Stop-Process -Force -ErrorAction SilentlyContinue
                           Start-Sleep -Seconds 2
                           $freed = 0
                           foreach ($root in (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'), (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data')) {
                               foreach ($pd in Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' }) {
                                   foreach ($c in 'Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage') {
                                       $d = Join-Path $pd.FullName $c
                                       if (-not (Test-Path -LiteralPath $d)) { continue }
                                       $freed += (Get-ChildItem -LiteralPath $d -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                                       Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                                   }
                               }
                           }
                           '{0:N0} Mo libérés' -f ($freed / 1MB) } }
    DiskClean     = @{ Label = 'Libérer de l''espace'; Help = 'Propose les éléments supprimables sans risque, à cocher (temporaires, caches, corbeille, veille prolongée…)'; User = { Invoke-DiskCleanup } }
    PrintDefault  = @{ Label = 'Fixer l''imprimante par défaut'; Help = 'Windows ne change plus l''imprimante par défaut selon la dernière utilisée'
                       User = { Set-ItemProperty 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Windows' LegacyDefaultPrinterMode 1 -Type DWord } }
    OfficeRepair  = @{ Label = 'Réparer Office'; Help = 'Réparation rapide de Microsoft 365, sans connexion Internet. Les applications Office sont fermées.'; Visible = $true
                       Confirm = "Les applications Office (Word, Excel, Outlook…) vont être fermées pendant la réparation rapide (quelques minutes).`nEnregistrer les documents ouverts avant."
                       Admin = '$c = Get-ItemProperty ''HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration''; $exe = Join-Path $env:CommonProgramFiles ''Microsoft Shared\ClickToRun\OfficeC2RClient.exe''; if (-not (Test-Path -LiteralPath $exe)) { throw ''Outil de réparation Office introuvable'' }; Write-Host ''Réparation rapide d''''Office en cours…''; $p = Start-Process $exe -ArgumentList (''scenario=Repair platform='' + $c.Platform + '' culture='' + $c.ClientCulture + '' RepairType=QuickRepair forceappshutdown=True DisplayLevel=True'') -PassThru -Wait; if ($p.ExitCode) { throw (''Code '' + $p.ExitCode) }' }
    DefenderScan  = @{ Label = 'Analyse rapide'; Help = 'Met à jour les signatures puis lance une analyse rapide Microsoft Defender (quelques minutes)'; Visible = $true
                       Admin = 'Write-Host ''Mise à jour des signatures puis analyse rapide Microsoft Defender…''; Update-MpSignature -ErrorAction SilentlyContinue; Start-MpScan -ScanType QuickScan' }
    WuNoAutoReboot = @{ Label = 'Plus de redémarrage en journée'; Help = 'Heures d''activité 7 h – 20 h et pas de redémarrage automatique de Windows Update tant qu''une session est ouverte'
                       Confirm = "Windows Update ne redémarrera plus le poste entre 7 h et 20 h, ni tant qu'une session est ouverte.`nLes mises à jour s'installent toujours ; le redémarrage se fera le soir, ou quand l'utilisateur le choisira."
                       Admin = '$p = ''HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate''; foreach ($k in $p, "$p\AU") { if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null } }; Set-ItemProperty $p SetActiveHours 1 -Type DWord; Set-ItemProperty $p ActiveHoursStart 7 -Type DWord; Set-ItemProperty $p ActiveHoursEnd 20 -Type DWord; Set-ItemProperty "$p\AU" NoAutoRebootWithLoggedOnUsers 1 -Type DWord' }
    RdpNoUdp      = @{ Label = 'Bureau à distance en TCP'; Help = 'Le client Bureau à distance n''utilise plus UDP : un peu moins fluide, mais bien plus stable via un VPN ou un Wi-Fi faible'
                       Confirm = "Le Bureau à distance de ce PC passera uniquement par TCP.`nC'est la correction habituelle des déconnexions via VPN ou Wi-Fi ; l'image peut être un peu moins fluide.`nEffet à la prochaine connexion."
                       Admin = '$k = ''HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services\Client''; if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }; Set-ItemProperty $k fClientDisableUDP 1 -Type DWord' }
    Firewall      = @{ Label = 'Réactiver le pare-feu'; Help = 'Active le pare-feu Windows sur les réseaux domaine, privé et public'; Admin = $FirewallScript }
    SearchStart   = @{ Label = 'Relancer la recherche'; Help = 'Remet la Recherche Windows en démarrage automatique et la démarre (index des fichiers et d''Outlook)'; Admin = 'Set-Service WSearch -StartupType Automatic; Start-Service WSearch' }
    BluetoothStart = @{ Label = 'Démarrer le Bluetooth'; Help = 'Démarre le service Bluetooth (casques, souris, claviers sans fil)'; Admin = $BluetoothStartScript }
    RestoreEnable = @{ Label = 'Activer les points de restauration'; Help = 'Active la protection du système sur le disque de Windows et crée un point de restauration maintenant'
                       Admin = 'Enable-ComputerRestore -Drive "$env:SystemDrive\"; Checkpoint-Computer -Description ''XPhare'' -RestorePointType MODIFY_SETTINGS' }
    BackupOpen    = @{ Label = 'Ouvrir la sauvegarde'; Help = 'Ouvre Paramètres › Comptes › Sauvegarde Windows (dossiers dans OneDrive)'; NoJournal = $true; User = { Start-Process 'ms-settings:backup'; 'Paramètres de sauvegarde ouverts' } }
    AppsOpen      = @{ Label = 'Ouvrir les applications'; Help = 'Ouvre Paramètres › Applications pour réparer ou réinitialiser l''application'; NoJournal = $true; User = { Start-Process 'ms-settings:appsfeatures'; 'Paramètres › Applications ouvert' } }
    SMB1          = @{ Label = 'Désactiver SMBv1'; Help = 'Coupe le protocole SMBv1 (partage et accès). Redémarrage nécessaire.'
                       Admin = 'Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction SilentlyContinue; Disable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -NoRestart -ErrorAction SilentlyContinue | Out-Null'
                       Confirm = "Désactive le protocole SMBv1.`nUn vieux NAS, copieur ou serveur qui ne connaît que SMBv1 ne sera plus accessible.`nRedémarrage nécessaire ensuite." }
    # Corrections avec cible (FixArg donné par la ligne du diagnostic) : logiciel, service.
    AppRepair     = @{ Label = 'Réparer le logiciel'; Help = 'Met à jour le logiciel en cause (winget) ou le répare (Windows Installer), puis relance son service. S''il plante encore ensuite, la désinstallation est proposée.'
                       NeedsArg = $true; Visible = $true; Admin = $AppRepairScript }
    AppUninstall  = @{ Label = 'Désinstaller le logiciel'; Help = 'Désinstalle le logiciel qui plante encore après sa mise à jour ou sa réparation'; NeedsArg = $true; Visible = $true; KeepConfirm = $true
                       Admin = $AppUninstallScript; Confirm = "Le logiciel lié à « {0} » va être désinstallé.`nÀ réinstaller depuis le site de l'éditeur s'il sert au client." }
    ServiceRestart = @{ Label = 'Démarrer le service'; Help = 'Démarre (ou redémarre) le service en erreur et vérifie qu''il reste démarré ; sinon, réparer le logiciel qui le fournit'; NeedsArg = $true; Admin = $ServiceRestartScript }
    ServiceRestartWin = @{ Label = 'Démarrer le service'; Help = 'Démarre (ou redémarre) le service de Windows en erreur ; sinon, réparer les fichiers système'; NeedsArg = $true; Admin = $ServiceRestartScript }
    ServiceDisable = @{ Label = 'Désactiver le service orphelin'; Help = 'Le programme de ce service n''existe plus (logiciel mal désinstallé) : le service est arrêté et désactivé (réversible)'; NeedsArg = $true; Admin = $ServiceDisableScript
                        Confirm = "Le service « {0} » sera désactivé : son programme n'existe plus sur le poste.`n(Réversible : Services › Type de démarrage.)" }
    ServiceEnable = @{ Label = 'Réactiver le service'; Help = 'Remet le démarrage par défaut de Windows (automatique ou manuel) à ce service indispensable, puis le démarre'; NeedsArg = $true; Admin = $ServiceEnableScript
                       Confirm = "Le service « {0} » va être réactivé avec son démarrage par défaut de Windows.`n(Il avait peut-être été désactivé exprès par un logiciel d'optimisation ou un technicien.)" }
    ServicePathQuote = @{ Label = 'Protéger le chemin du service'; Help = 'Met le chemin du programme du service entre guillemets : un programme déposé dans le chemin ne peut plus être lancé à sa place (l''ancienne valeur est notée dans le compte rendu)'; NeedsArg = $true; Admin = $ServicePathQuoteScript
                       Confirm = "Le chemin du programme du service « {0} » va être mis entre guillemets (registre, réversible).`nLe service fonctionne ensuite comme avant." }
    ServiceDisableUseless = @{ Label = 'Désactiver le service'; Help = 'Arrête et désactive ce service inutile sur un serveur (réversible : Services › Type de démarrage)'; NeedsArg = $true; Admin = $ServiceDisableScript
                       Confirm = "Le service « {0} » va être arrêté et désactivé (réversible : Services › Type de démarrage)." }
    ServiceManual = @{ Label = 'Passer le service en manuel'; Help = 'Service lancé à la demande, ou ancien service remplacé : il ne démarre plus avec Windows et ne remonte plus d''erreur ; il est lancé quand il sert (réversible)'; NeedsArg = $true; Admin = $ServiceManualScript }
    ServiceDelayed = @{ Label = 'Démarrage différé'; Help = 'Le service démarre un peu après Windows (démarrage différé) : il n''expire plus pendant le démarrage'; NeedsArg = $true; Admin = $ServiceDelayedScript }
    # Serveur (132) : sur un serveur, toute correction avec question la garde, même dans « Tout corriger ».
    RoleServicesStart = @{ Label = 'Démarrer les services des rôles'; Help = 'Démarre les services des rôles du serveur (AD, DNS, DHCP, IIS, Hyper-V, Bureau à distance…) arrêtés alors qu''ils démarrent avec Windows, et vérifie qu''ils restent démarrés'; Admin = $RoleServicesStartScript
        Confirm = "Démarre tous les services des rôles du serveur réglés en démarrage automatique et arrêtés.`nUn service arrêté volontairement (migration, maintenance) sera aussi démarré." }
    AdReplSync    = @{ Label = 'Forcer la réplication AD'; Help = 'Réplique tout l''annuaire avec tous les contrôleurs du domaine (repadmin /syncall /AdeP)'; Admin = $AdReplSyncScript
                       Confirm = "Force la réplication de tout l'annuaire avec les autres contrôleurs du domaine (trafic réseau pendant quelques minutes)." }
    VssRestart    = @{ Label = 'Relancer les clichés instantanés'; Help = 'Redémarre les services de clichés instantanés (VSS) pour débloquer les sauvegardes'; Admin = $VssRestartScript
                       Confirm = "Redémarre les services de clichés instantanés (VSS).`nNe pas lancer pendant une sauvegarde en cours : elle échouerait." }
    VssWriterReset = @{ Label = 'Redémarrer le service de l''enregistreur'; Help = 'Redémarre le service qui porte l''enregistreur VSS en échec : l''enregistreur redevient stable et les sauvegardes repassent'; NeedsArg = $true; Admin = $VssWriterResetScript
                       Confirm = "Le service {0} va être redémarré : ce qu'il fournit (annuaire, machines virtuelles, base de données…) est interrompu quelques secondes.`nÀ faire hors heures de travail si possible." }
    IisPoolStart  = @{ Label = 'Démarrer le pool'; Help = 'Démarre le pool d''applications IIS arrêté'; NeedsArg = $true; Admin = $IisPoolStartScript
        Confirm = "Remet en marche le pool d'applications « {0} ».`nS'il a été arrêté volontairement (maintenance, site coupé), le laisser arrêté." }
    IisSiteStart  = @{ Label = 'Démarrer le site'; Help = 'Démarre le site IIS arrêté'; NeedsArg = $true; Admin = $IisSiteStartScript
        Confirm = "Remet en ligne le site « {0} ».`nS'il a été arrêté volontairement (maintenance, site coupé), le laisser arrêté." }
    SmbSigning    = @{ Label = 'Exiger la signature SMB'; Help = 'Les partages du serveur exigent la signature SMB (protège contre le relais NTLM)'; Admin = $SmbSigningScript
                       Confirm = "Les partages du serveur exigeront la signature SMB.`nUn vieux copieur ou NAS qui dépose des fichiers sur un partage peut ne plus y arriver (réversible : Annuler la correction)." }
    DcSpoolerOff  = @{ Label = 'Désactiver le spouleur'; Help = 'Arrête et désactive le service d''impression sur ce contrôleur de domaine (faille PrintNightmare)'; Admin = $DcSpoolerOffScript
                       Confirm = "Le service d'impression est arrêté et désactivé sur ce contrôleur de domaine.`nPlus aucune impression ne passera par ce serveur (réversible : Annuler la correction)." }
    RdsLogoffDisconnected = @{ Label = 'Fermer les sessions abandonnées'; Help = 'Ferme les sessions Bureau à distance déconnectées et inactives depuis plus de 24 h'; Admin = $RdsLogoffScript
                       Confirm = "Les sessions déconnectées et inactives depuis plus de 24 h sont fermées.`nCe que les utilisateurs n'ont pas enregistré dans ces sessions est perdu." }
    AdDisableInactive = @{ Label = 'Désactiver les comptes inactifs'; Help = "Désactive les comptes du domaine sans connexion depuis plus d'un an, revérifiés un par un (ni l'Administrateur intégré ni les comptes de service). Ils restent réactivables ; liste gardée dans $AdminDir\Comptes_desactives.txt"; NeedsArg = $true; Admin = $AdDisableInactiveScript
                       Confirm = "Désactive ces comptes du domaine, sans connexion depuis plus d'un an :`n{0}`n`nIls ne pourront plus se connecter (réactivables ensuite). Vérifier avec le client qu'aucun ne sert encore (compte de scanner, de logiciel…)." }
    IisLogPurge   = @{ Label = 'Purger les anciens journaux IIS'; Help = 'Supprime les journaux des sites IIS de plus de 90 jours (dossiers W3SVC, FTPSVC, SMTPSVC) pour libérer de la place'; Admin = $IisLogPurgeScript
                       Confirm = "Supprime définitivement les journaux IIS de plus de 90 jours.`nIls ne pourront plus servir à retrouver d'anciens accès au site." }
    RdsLicensingOpen = @{ Label = 'Diagnostic des licences'; Help = 'Ouvre le diagnostic des licences Bureau à distance (mode, serveur de licences, licences disponibles)'
                       User = { $p = Join-Path $env:windir 'System32\lsdiag.msc'; if (-not (Test-Path -LiteralPath $p)) { throw 'Diagnostic des licences absent : installer la fonctionnalité RSAT-RDS-Licensing-Diagnosis-UI' }; Start-Process mmc.exe "`"$p`""; 'Diagnostic des licences Bureau à distance ouvert' } }
    # Corrections sans cible : pilotes, test de la mémoire, stratégies, Visual C++, index, fichier d'échange.
    DriverUpdate  = @{ Label = 'Installer les pilotes'; Help = 'Recherche et installe les pilotes et micrologiciels proposés par Windows Update (carte graphique, stockage, BIOS sur certains PC)'; Visible = $true; Admin = $DriverUpdateScript }
    MemTest       = @{ Label = 'Planifier le test de la mémoire'; Help = 'Programme le test de la mémoire de Windows au prochain démarrage (15 à 30 minutes, écran bleu de test) ; le résultat est relu ici au lancement suivant'
                       Admin = '& bcdedit.exe /bootsequence ''{memdiag}'' | Out-Null; if ($LASTEXITCODE) { throw "bcdedit : code $LASTEXITCODE" }'
                       AskReboot = "Le test de la mémoire se lancera au prochain démarrage (15 à 30 minutes), puis Windows redémarrera normalement.`nLe résultat sera affiché ici au prochain lancement de l'outil." }
    GpUpdate      = @{ Label = 'Réappliquer les stratégies'; Help = 'Relance l''application des stratégies de groupe (gpupdate /force)'; Admin = '& cmd.exe /c "echo N| gpupdate.exe /force" | Out-Null' }
    VcRedist      = @{ Label = 'Installer Visual C++'; Help = 'Installe ou met à jour les bibliothèques Microsoft Visual C++ (x64 et x86) avec winget'; Visible = $true; Admin = $VcRedistScript }
    SearchReset   = @{ Label = 'Reconstruire l''index'; Help = 'Reconstruit l''index de la Recherche Windows (recherche incomplète pendant quelques heures)'
                       Admin = 'Stop-Service WSearch -Force; Set-ItemProperty ''HKLM:\SOFTWARE\Microsoft\Windows Search'' -Name SetupCompletedSuccessfully -Value 0 -Type DWord; Set-Service WSearch -StartupType Automatic; Start-Service WSearch' }
    PagefileAuto  = @{ Label = 'Fichier d''échange automatique'; Help = 'Laisse Windows gérer la taille du fichier d''échange (rapports d''écran bleu de nouveau enregistrés)'
                       Admin = '$cs = Get-CimInstance Win32_ComputerSystem; Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $true }'
                       AskReboot = 'Le nouveau réglage du fichier d''échange s''applique au prochain démarrage.' }
    # Second avis antivirus (outils de Microsoft), réparations profondes, confidentialité : scripts dans le module 128.
    SafetyScanner = @{ Label = 'Second avis Microsoft'; Help = 'Télécharge Microsoft Safety Scanner (signature vérifiée), analyse le poste et supprime les menaces trouvées (10 à 30 minutes)'; Visible = $true; Admin = $SafetyScannerScript }
    DefenderOffline = @{ Label = 'Analyse hors ligne'; Help = 'Redémarre le PC dans l''analyse Microsoft Defender hors ligne (15 minutes) : retire les menaces qui se cachent quand Windows tourne'; KeepConfirm = $true
                         Confirm = "Le PC va redémarrer TOUT DE SUITE pour une analyse Microsoft Defender hors ligne (15 minutes environ), puis Windows redémarrera normalement.`nEnregistrer les documents ouverts avant. Le résultat est dans Sécurité Windows › Historique de protection."
                         Admin = $DefenderOfflineScript }
    WmiRepair     = @{ Label = 'Réparer WMI'; Help = 'Vérifie le dépôt WMI, le récupère s''il est incohérent, le réinitialise en dernier recours'; Visible = $true; Admin = $WmiRepairScript }
    ProfilePerms  = @{ Label = 'Réparer les droits du profil'; Help = 'Remet le propriétaire et les droits hérités sur les fichiers du compte de la session (« Accès refusé » dans ses propres dossiers)'; Visible = $true
                       Confirm = "Les droits de tous les fichiers du profil de la session ouverte vont être remis par défaut (quelques minutes).`nUn point de restauration est créé avant."
                       Admin = $ProfilePermsScript }
    Privacy       = @{ Label = 'Réglages de confidentialité'; Help = 'Télémétrie au minimum, pas d''identifiant de publicité, d''historique d''activités ni d''envoi de la saisie, pour tous les comptes ; annulable'
                       Admin = (New-PrivacyScript (Get-PrivacyDefaultKeys)) }
    # Réparation automatique d'un thème (étapes sûres dans l'ordre, voir $ThemeAutoRepair) : traitée par Invoke-AutoRepair.
    AutoRepair    = @{ Label = 'Réparer automatiquement'; Help = 'Lance dans l''ordre les corrections sûres du thème et s''arrête dès que le problème a disparu'; NoLearn = $true; User = { 'Fait' } }
}

# Réparation de l'image Windows et des fichiers système (DISM puis SFC), comme la tuile du panier : correction de
# secours quand Windows Update reste bloqué ou qu'un code d'erreur désigne des fichiers système endommagés.
$DiagFixes.SystemRepair = @{ Label = 'Réparation système'; Help = 'Répare l''image Windows (DISM) puis les fichiers système (SFC). 10 à 30 minutes.'
                             Confirm = "Réparation de l'image Windows (DISM) puis des fichiers système (SFC) : 10 à 30 minutes, le poste reste utilisable.`nUn redémarrage est conseillé ensuite."
                             User = { Repair-System } }

# Corrections sans risque ni question : appliquées ensemble par « Corriger les points sûrs ».
foreach ($k in 'DnsRenew', 'SpoolerStart', 'Audiosrv', 'OneDriveStart', 'CamAllow', 'MicAllow', 'Firewall', 'TimeSync', 'NetPower', 'PrintDefault') { $DiagFixes[$k].Safe = $true }

# Correction suivante quand celle-ci n'a pas réglé le point (vu à l'analyse qui suit) : proposée à sa place,
# comme l'escalade d'un technicien (renouveler l'adresse, puis réinitialiser le réseau…).
$FixChains = @{
    DnsRenew = 'NetStack'; SpoolerStart = 'Spooler'; Spooler = 'Reboot'; PnpRescan = 'Reboot'; Audiosrv = 'Reboot'; TeamsCache = 'Reboot'
    WuReset = 'SystemRepair'; OfficeRepair = 'OutlookProfile'; OneDriveStart = 'Reboot'; DefenderUpdate = 'Reboot'; NetPower = 'Reboot'
    StrongCrypto = 'Reboot'; UsbSuspendOff = 'Reboot'; BrowserCache = 'Reboot'; ActivationTry = 'Reboot'
    AppRepair = 'AppUninstall'; ServiceRestart = 'AppRepair'; ServiceDelayed = 'ServiceManual'; ServiceRestartWin = 'SystemRepair'; DriverUpdate = 'Reboot'
    DefenderScan = 'SafetyScanner'; SafetyScanner = 'DefenderOffline'
}
foreach ($k in $FixChains.Keys) { $DiagFixes[$k].Then = $FixChains[$k] }

# Protection avant correction (Invoke-DiagFix) :
#   Restore     point de restauration du système avant la correction, si la protection du système est active ;
#   Backup      valeurs de registre « chemin|valeur » relevées avant (chemin terminé par \* : chaque sous-clé),
#               remises par « Annuler la dernière correction » ;
#   BackupFiles fichiers copiés avant, remis de même.
# Le relevé est fait par la fenêtre administrateur, dans le dossier protégé XPhare-Admin\Annulations.
$DiagFixes.NetStack.Restore = $true
$DiagFixes.SMB1.Restore = $true
$DiagFixes.HostsReset.BackupFiles = @(Join-Path $env:SystemRoot 'System32\drivers\etc\hosts')
$DiagFixes.NetPower.Backup = @('HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}\*|PnPCapabilities')
$DiagFixes.ProxySync.Backup = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections|WinHttpSettings')
$DiagFixes.ProxyReset.Backup = $DiagFixes.ProxySync.Backup
$DiagFixes.StrongCrypto.Backup = @(
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319',
                   'HKLM:\SOFTWARE\Microsoft\.NETFramework\v2.0.50727', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v2.0.50727') { "$k|SchUseStrongCrypto"; "$k|SystemDefaultTlsVersions" }
    'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\TLS 1.2\Client|Enabled'
    'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\TLS 1.2\Client|DisabledByDefault')
$DiagFixes.WuNoAutoReboot.Backup = @(
    foreach ($n in 'SetActiveHours', 'ActiveHoursStart', 'ActiveHoursEnd') { "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate|$n" }
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU|NoAutoRebootWithLoggedOnUsers')
$DiagFixes.RdpNoUdp.Backup = @('HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services\Client|fClientDisableUDP')
$DiagFixes.Privacy.Backup = Get-PrivacyBackup
$DiagFixes.ProfilePerms.Restore = $true

# Thèmes. Tools : boutons toujours affichés sous le titre du thème (glyphe, libellé, action).
$DiagThemes = [ordered]@{
    Stability   = @{ Label = 'Stabilité'; Glyph = 'E7BA'; Fn = 'Get-DiagStability'; Needs = 'Get-CrashAdvice', 'Get-CrashFix', 'ConvertTo-CrashRows', 'Select-PresentDiskEvents'; Hint = 'Écrans bleus expliqués (code, cause, minidumps), arrêts brutaux, pilote graphique qui décroche, erreurs matérielles et disque, applications qui plantent avec le module fautif, indice de fiabilité sur 30 jours, résultat du test de la mémoire'
                     Tools = @(@('E8A7', 'Moniteur de fiabilité', { Start-Process perfmon.exe '/rel' }),
                               @('E7E8', 'Test de la mémoire au redémarrage', { Invoke-DiagFix 'MemTest' 'Stability' }),
                               @('E7F4', 'Analyser un autre poste', { Invoke-RemoteDiag })) }
    Events      = @{ Label = 'Journaux et fiabilité'; Glyph = 'E9D9'; Fn = 'Get-DiagJournals'
                     Needs = 'Get-KnownEvents', 'Get-EventIgnoreList', 'Group-DiagEvents', 'ConvertTo-EventRows', 'ConvertTo-ReliabilityRows', 'Get-CrashAdvice', 'Get-CrashFix', 'Update-ServiceRows', 'Merge-GamingRows'
                     Hint = 'Erreurs des journaux de Windows sur 7 jours expliquées (services, DNS, heure, domaine, TLS, pilotes, disque, Secure Boot…) avec leur solution, erreurs répétées inconnues, et historique de fiabilité : plantages logiciel par logiciel, installations échouées'
                     Tools = @(@('E8A7', 'Observateur d''événements', { Start-Process eventvwr.msc }), @('E8A7', 'Moniteur de fiabilité', { Start-Process perfmon.exe '/rel' })) }
    Key         = @{ Label = 'Clé USB de l''outil'; Glyph = 'E88E'; Fn = 'Get-DiagKey'; Needs = 'Get-KeyToolDirs', 'Test-ToolOnKey'; Manual = $true
                     Hint = 'Place libre, système de fichiers (FAT32 : rien au-delà de 4 Go), lecture seule, état du disque, erreurs de lecture, vitesse et intégrité (16 Mo écrits puis relus)'
                     Tools = @(, @('E8A7', 'Ouvrir la clé', { $k = @(@(if (Test-ToolOnKey) { $RootPath }) + @(Get-KeyToolDirs))[0]; if ($k) { Start-Process explorer.exe "`"$k`"" } else { Show-Toast 'Aucune clé de l''outil branchée' 'warn' } })) }
    Timeline    = @{ Label = 'Chronologie'; Glyph = 'E81C'; Fn = 'Get-DiagTimeline'; Hint = 'Les 14 derniers jours, jour par jour : logiciels installés, mises à jour, pilotes, et problèmes (écrans bleus, plantages, Wi-Fi, disque) ; ce qui a changé juste avant les premiers problèmes'
                     Tools = @(, @('E8A7', 'Moniteur de fiabilité', { Start-Process perfmon.exe '/rel' })) }
    Performance = @{ Label = 'Performance'; Glyph = 'EC4A'; Fn = 'Get-DiagPerformance'; Hint = 'Durée du démarrage et temps perdu par programme, programmes au démarrage (à désactiver en un clic), processeur, mémoire, vitesse du disque, fréquence permise du processeur, surchauffe'
                     Tools = @(@('E9D9', 'Enregistreur de lenteur', { Show-SlowRecorder }), @('E7E8', 'Programmes au démarrage', { Invoke-DiagFix 'StartupManage' 'Performance' }), @('E9F5', 'Libérer la mémoire', { Invoke-DiagFix 'MemFree' 'Performance' }), @('E771', 'Réglages légers', { Invoke-DiagFix 'LightTweaks' 'Performance' }), @('E8A7', 'Gestionnaire des tâches', { Start-Process taskmgr.exe })) }
    Disk        = @{ Label = 'Espace disque'; Glyph = 'E8B7'; Fn = 'Get-DiagDisk'; Hint = 'Place libre, ce qui remplit le disque (temporaires, caches, Windows.old, veille prolongée, Outlook…), dossiers du compte et des profils, système de fichiers à vérifier'
                     Tools = @(@('E8A7', 'Nettoyage de disque Windows', { Start-Process cleanmgr.exe }), @('E8A7', 'Paramètres de stockage', { Start-Process 'ms-settings:storagesense' }),
                               @('E777', 'Récupérer des fichiers effacés', { Start-FileRecovery })) }
    Updates     = @{ Label = 'Windows Update'; Glyph = 'E72C'; Fn = 'Get-DiagUpdates'; Hint = 'Services, réglages et stratégies, dernière recherche et installation, mises à jour en échec avec leur code expliqué, place disponible'
                     Tools = @(@('E8A7', 'Windows Update', { Start-Process 'ms-settings:windowsupdate' }), @('E8A7', 'Historique des mises à jour', { Start-Process 'ms-settings:windowsupdate-history' })) }
    Hardware    = @{ Label = 'Matériel'; Glyph = 'E950'; Fn = 'Get-DiagHardware'; Hint = 'Disques (température, heures, erreurs), barrettes de mémoire, batterie et cycles, processeur et virtualisation, carte graphique, station d''accueil et USB, périphériques USB qui se reconnectent, veille et réveils'
                     Needs = 'Get-LocalWarranty', 'Format-WarrantyRow'
                     Tools = @(@('E8A7', 'Gestionnaire de périphériques', { Start-Process devmgmt.msc }), @('E8F1', 'Garantie du constructeur', { Open-Warranty }),
                               @('E7E8', 'Diagnostic matériel au démarrage', { Show-BootDiagnostic })) }
    Network     = @{ Label = 'Réseau'; Glyph = 'E968'; Fn = 'Get-DiagNetwork'; Hint = 'Wi-Fi ou câble, carte et pilote, type de réseau, fichier hosts, conflit d''adresse, lecteurs réseau, IP, box, DNS, Internet, proxy et VPN, proxy de Windows, connexions HTTPS interceptées, domaine'
                     Tools = @(@('E9D9', 'Surveillance du réseau', { Show-NetMonitor }), @('E8A7', 'Paramètres réseau', { Start-Process 'ms-settings:network-status' }), @('E72C', 'Réinitialiser le réseau', { Invoke-DiagFix 'NetStack' 'Network' })) }
    NetDeep     = @{ Label = 'Réseau approfondi'; Client = $true; Glyph = 'E774'; Fn = 'Get-DiagNetDeep'; Hint = 'Décrochages Wi-Fi, réseaux voisins et canaux, chemin vers Internet, taille des paquets (MTU), serveurs DNS un par un, conflit VPN, débits et latence pendant un téléchargement'
                     Tools = @(@('E9D9', 'Surveillance du réseau', { Show-NetMonitor }), @('E8A7', 'Rapport Wi-Fi de Windows', { Open-WlanReport })) }
    Rdp         = @{ Label = 'Bureau à distance'; Client = $true; Glyph = 'E7F4'; Fn = 'Get-DiagRdp'; Hint = 'Connexions vers un serveur et sessions reçues : chaque déconnexion, sa cause (réseau, serveur, connexion impossible), ce qui l''explique sur ce PC et la solution'
                     Tools = @(@('E9D9', 'Surveillance du réseau', { Show-NetMonitor }), @('E8A7', 'Connexion Bureau à distance', { Start-Process mstsc.exe })) }
    Lan         = @{ Label = 'Réseau du client'; Glyph = 'E80F'; Fn = 'Get-DiagLan'; Manual = $true; Hint = 'Serveurs et services (Microsoft 365, Teams, domaine, lignes « Réseau » du catalogue) et inventaire des appareils du réseau local'
                     Confirm = "Teste les services du client puis recense les appareils du réseau local : ping et quelques ports sur chaque adresse du réseau du PC.`n`nÀ faire avec l'accord du client, sur son réseau seulement."
                     Tools = @(@('E722', 'Capture réseau (60 s)', { Start-NetCapture }), @('E7F4', 'Analyser un autre poste', { Invoke-RemoteDiag })) }
    Office      = @{ Label = 'Bureautique'; Client = $true; Glyph = 'E715'; Fn = 'Get-DiagOffice'; Hint = 'Caméra, micro et son, Outlook, Microsoft 365 (licence, découverte de la boîte, authentification), OneDrive (fichiers en conflit), Teams, navigateurs (extensions, cache)'
                     Tools = @(@('E8A7', 'Courrier (profils Outlook)', { Start-Process control.exe 'mlcfg32.cpl' }), @('E8A7', 'Confidentialité caméra', { Start-Process 'ms-settings:privacy-webcam' }),
                               @('E897', 'Assistant Microsoft (Get Help)', { Start-MicrosoftGetHelp })) }
    Print       = @{ Label = 'Impression'; Glyph = 'E749'; Fn = 'Get-DiagPrint'; Hint = 'Service et file d''impression, imprimante par défaut, chaque imprimante : port joignable, port WSD instable, pilote générique, état'
                     Tools = @(@('E8A7', 'Imprimantes', { Start-Process 'ms-settings:printers' }), @('E8A7', 'Gestion de l''impression', { Start-Process printmanagement.msc })) }
    Logon       = @{ Label = 'Session et compte'; Glyph = 'E77B'; Fn = 'Get-DiagLogon'; Hint = 'Profil temporaire ou en double, durée des stratégies de groupe, erreurs de GPO, contrôleur de domaine et dernière application des stratégies, compte du domaine (mot de passe, verrouillage, mauvais essais), identifiants enregistrés'
                     Tools = @(, @('E8A7', 'Gestionnaire d''identification', { Start-Process control.exe '/name Microsoft.CredentialManager' })) }
    System      = @{ Label = 'Windows et sauvegarde'; Glyph = 'E770'; Fn = 'Get-DiagSystem'
                     Needs = 'Get-BackupState', 'Get-BackupSoftwarePatterns', 'Get-RestoreState', 'Test-SystemFilesCorrupt', 'Test-CbsCorrupt', 'Get-ExpiringCertificates'
                     Hint = 'Sauvegarde des documents (OneDrive, Historique des fichiers, logiciel de sauvegarde), points de restauration, Recherche Windows, Bluetooth, applications du Store abîmées, certificats personnels expirés, fichiers système abîmés'
                     Tools = @(@('E8A7', 'Protection du système', { Start-Process SystemPropertiesProtection.exe }), @('E8A7', 'Options d''indexation', { Start-Process control.exe 'srchadmin.dll' }),
                               @('E8F1', 'Sauvegarder les données', { Start-DataBackup }), @('E90F', 'Réparer WMI', { Invoke-DiagFix 'WmiRepair' 'System' }),
                               @('E72E', 'Réparer les droits du profil', { Invoke-DiagFix 'ProfilePerms' 'System' })) }
    Services    = @{ Label = 'Services'; Glyph = 'E912'; Fn = 'Get-DiagServices'
                     Needs = 'Add-ServerRow', 'Get-EssentialServices', 'Test-ServiceStopNormal', 'Get-ServiceExePath', 'Get-ServiceIssues'
                     Hint = 'Services indispensables désactivés, services automatiques arrêtés, services orphelins (programme supprimé), arrêts brutaux répétés, compte de service refusé, chemins sans guillemets (faille connue), services inutiles sur un serveur'
                     Tools = @(@('E8A7', 'Services', { Start-Process services.msc }), @('E8A7', 'Observateur d''événements', { Start-Process eventvwr.msc })) }
    Security    = @{ Label = 'Sécurité'; Glyph = 'EA18'; Fn = 'Get-DiagSecurity'; Hint = 'Pare-feu, Secure Boot, TPM, administrateurs, SMBv1, Bureau à distance, UAC, exclusions Defender, chiffrement des connexions (TLS)'
                     Tools = @(@('E8A7', 'Sécurité Windows', { Start-Process 'windowsdefender:' }), @('E721', 'Second avis Microsoft', { Invoke-DiagFix 'SafetyScanner' 'Security' }),
                               @('E7E8', 'Analyse hors ligne', { Invoke-DiagFix 'DefenderOffline' 'Security' }), @('E72E', 'Confidentialité', { Invoke-DiagFix 'Privacy' 'Security' })) }
    # Serveur seulement (Server = $true) ; Client = $true : masqué sur un serveur.
    ServerRoles = @{ Label = 'Rôles du serveur'; Server = $true; Glyph = 'E770'; Fn = 'Get-DiagServerRoles'
                     Needs = 'Get-ServerRoleTable', 'Get-ServerDetectedRoles', 'Add-ServerRow', 'ConvertFrom-RepadminCsv', 'Add-ServerAdRows', 'Add-ServerDnsRows', 'Add-ServerDhcpRows', 'Add-ServerPrintRows', 'Add-ServerIisRows', 'Add-ServerHyperVRows'
                     Hint = 'Rôles reconnus (Active Directory, DNS, DHCP, fichiers, impression, IIS, Hyper-V, Bureau à distance, WSUS…) et leurs services, réplication AD et SYSVOL, heure du contrôleur, résolution DNS, étendues DHCP, imprimantes partagées, pools IIS, machines virtuelles et points de contrôle'
                     Tools = @(@('E8A7', 'Gestionnaire de serveur', { Start-Process ServerManager.exe }), @('E8A7', 'Services', { Start-Process services.msc }), @('E8A7', 'Observateur d''événements', { Start-Process eventvwr.msc })) }
    ServerBackup = @{ Label = 'Sauvegarde et stockage'; Server = $true; Glyph = 'E8F1'; Fn = 'Get-DiagServerBackup'
                     Needs = 'Add-ServerRow', 'Add-ServerWbRows', 'Add-ServerVeeamRows', 'Add-ServerVssRows', 'ConvertFrom-VssWriters', 'Get-VssWriterService', 'Add-ServerVolumeRows', 'Add-ServerDiskRows', 'Add-ServerIisLogRows', 'Get-IisLogDirectory', 'Get-ServerRetention'
                     Hint = 'Sauvegarde Windows Server, Veeam ou autre logiciel (dernière réussite), enregistreurs VSS, place libre de chaque volume, anciens journaux IIS, disques physiques, espaces de stockage, alertes du contrôleur RAID, quotas de dossiers'
                     Tools = @(@('E8A7', 'Sauvegarde Windows Server', { Start-Process wbadmin.msc }), @('E8A7', 'Gestion des disques', { Start-Process diskmgmt.msc })) }
    ServerSecurity = @{ Label = 'Sécurité du serveur'; Server = $true; Glyph = 'E72E'; Fn = 'Get-DiagServerSecurity'
                     Needs = 'Add-ServerRow', 'Get-ServerSupportEnd', 'Test-PrivateAddress', 'Add-ServerPolicyRows', 'Add-ServerLogonRows', 'Add-ServerAdAccountRows', 'Add-ServerCertRows', 'Select-ExpiringCertificates', 'Add-ServerHardeningRows', 'Get-ServerRetention'
                     Hint = 'Fin de support de Windows Server, redémarrage en attente, derniers correctifs, verrouillage des comptes, NTLM, signature SMB, spouleur sur un contrôleur, mots de passe refusés (attaque depuis Internet), certificats qui expirent, TLS 1.0 / 1.1, partages ouverts à tous, exclusions de Defender, administrateurs du domaine, compte krbtgt'
                     Tools = @(@('E8A7', 'Stratégie de sécurité locale', { Start-Process secpol.msc }), @('E8A7', 'Observateur d''événements', { Start-Process eventvwr.msc })) }
    ServerAd    = @{ Label = 'Annuaire Active Directory'; Server = $true; Glyph = 'E716'; Fn = 'Get-DiagServerAd'
                     Needs = 'Add-ServerRow', 'ConvertFrom-DcdiagOutput', 'Add-ServerFsmoRows', 'Add-ServerAdUserRows', 'Get-AdUserAccounts', 'Select-InactiveAdAccounts', 'Get-ServerRetention'
                     Hint = 'Contrôleur de domaine : tests dcdiag, rôles FSMO joignables, erreurs des stratégies de groupe, comptes inactifs depuis plus d''un an (désactivables), mots de passe qui n''expirent jamais'
                     Tools = @(@('E8A7', 'Utilisateurs et ordinateurs AD', { Start-Process dsa.msc }), @('E8A7', 'Gestion des stratégies de groupe', { Start-Process gpmc.msc }), @('E8A7', 'DNS', { Start-Process dnsmgmt.msc })) }
    ServerApps  = @{ Label = 'SQL, WSUS et DFS'; Server = $true; Glyph = 'E74C'; Fn = 'Get-DiagServerApps'
                     Needs = 'Add-ServerRow', 'Get-SqlInstances', 'Read-SqlDatabases', 'Get-SqlDatabaseIssues', 'Add-ServerSqlRows', 'Add-ServerWsusRows', 'Add-ServerDfsrRows'
                     Hint = 'SQL Server (service, bases hors ligne, sauvegardes de moins de 7 jours, journaux de transactions qui grossissent), WSUS (synchronisation, postes sans nouvelles), réplication DFS des dossiers partagés'
                     Tools = @(@('E8A7', 'Services', { Start-Process services.msc }), @('E8A7', 'Gestion DFS', { Start-Process dfsmgmt.msc })) }
    ServerRds   = @{ Label = 'Bureau à distance (RDS)'; Server = $true; Glyph = 'E7F4'; Fn = 'Get-DiagServerRds'
                     Needs = 'Add-ServerRow', 'Add-ServerRdsLicenseRows', 'ConvertFrom-QuserOutput', 'Add-ServerProfileRows', 'Add-ServerRdpCertRows'
                     Hint = 'Licences (mode, serveur de licences, délai de grâce, licences libres), sessions abandonnées, profils temporaires et FSLogix, certificat du Bureau à distance'
                     Tools = @(@('E8A7', 'Gestionnaire de licences', { Start-Process licmgr.exe }), @('E7E8', 'Diagnostic des licences', { Invoke-DiagFix 'RdsLicensingOpen' 'ServerRds' }), @('E8A7', 'Gestionnaire des tâches (utilisateurs)', { Start-Process taskmgr.exe })) }
}
# Serveur ($IsServer) : thèmes du poste client masqués, thèmes du serveur affichés (l'inverse sur un poste) ; réglages
# Windows du poste client retirés de « Configuration Windows » ; toute correction avec question la garde, même dans
# « Tout corriger », une réparation automatique ou les corrections sûres (aucune correction risquée sans question).
# Thèmes choisis d'après le Windows réellement installé ($IsServerDetected), pas d'après l'interface choisie à la main :
# sur un PC passé en interface serveur, les thèmes du serveur (sauvegarde Windows Server, Active Directory…) ne
# remonteraient que de fausses erreurs.
foreach ($k in @($DiagThemes.Keys)) { if (($IsServerDetected -and $DiagThemes[$k].Client) -or (-not $IsServerDetected -and $DiagThemes[$k].Server)) { $DiagThemes.Remove($k) } }
if ($IsServer) {
    $clientGroups = 'Icônes du bureau', 'Barre des tâches', 'Menu Démarrer', 'Publicités Windows', 'Applications par défaut', 'Navigateurs', 'Google Chrome', 'Microsoft Edge', 'Confidentialité'
    foreach ($k in @($SystemActions.Keys)) { if ($SystemActions[$k].Group -in $clientGroups -or $k -in 'LocalUser', 'FastBoot', 'Bloat', 'OemUpdate', 'DataBackup', 'Rdp') { $SystemActions.Remove($k) } }
    foreach ($a in $SystemActions.Values) { if ($a.Group -eq 'Poste') { $a.Group = 'Serveur' } }
    $SystemGroups.Insert(0, 'Serveur', $SystemGroups['Poste']); $SystemGroups.Remove('Poste')
    # Sur un serveur, redémarrer un service coupe tous les postes qui en dépendent (DNS, Netlogon, FSLogix…) : question posée.
    $DiagFixes.ServiceRestart.Confirm = "Démarre ou redémarre le service « {0} » sur ce serveur.`nLes utilisateurs qui en dépendent peuvent être coupés quelques secondes."
    foreach ($k in @($DiagFixes.Keys)) { if ($DiagFixes[$k].Confirm) { $DiagFixes[$k].KeepConfirm = $true } }
}
$DiagFixes.SmbSigning.Backup = @('HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters|RequireSecuritySignature')
$DiagFixes.DcSpoolerOff.Backup = @('HKLM:\SYSTEM\CurrentControlSet\Services\Spooler|Start')
# Contrôles du catalogue : rattachés au thème indiqué (clé ou libellé, sans tenir compte des accents), sinon
# regroupés dans le thème « Contrôles du catalogue », affiché seulement s'il en a.
function Resolve-CatalogTheme([string]$Theme) {
    $want = ConvertTo-DiagSlug $Theme
    if (-not $want) { return 'Catalog' }
    foreach ($k in $DiagThemes.Keys) { if ($want -in (ConvertTo-DiagSlug $k), (ConvertTo-DiagSlug $DiagThemes[$k].Label)) { return $k } }
    'Catalog'
}
foreach ($c in $CatalogChecks) {
    $c.ThemeKey = Resolve-CatalogTheme $c.Theme
    if ($c.Theme -and $c.ThemeKey -eq 'Catalog') { [void]$CatalogNotes.Add("Catalogue : thème « $($c.Theme) » inconnu pour le contrôle « $($c.Label) » : rangé dans Contrôles du catalogue") }
    if ($c.Fix -and -not $DiagFixes.Contains($c.Fix)) { [void]$CatalogNotes.Add("Catalogue : correction « $($c.Fix) » inconnue pour le contrôle « $($c.Label) » : ignorée"); $c.Fix = '' }
}
if (@($CatalogChecks | Where-Object { $_.ThemeKey -eq 'Catalog' }).Count) {
    $DiagThemes.Catalog = @{ Label = 'Contrôles du catalogue'; Glyph = 'E9D5'; Fn = 'Get-DiagCatalog'
                             Hint = "Vérifications propres au client, ajoutées dans XPhare_Catalogue.csv (type Contrôle) : services, registre, journaux, ports, fichiers, logiciels"
                             Tools = @(, @('E8A7', 'Ouvrir le catalogue', { Start-Process notepad.exe "`"$CatalogFile`"" })) }
}
function Get-ThemeCatalogChecks([string]$Key) { @($CatalogChecks | Where-Object { $_.ThemeKey -eq $Key }) }

# Assistant Microsoft Get Help (successeur de SaRA, retiré de Windows en mars 2026) : diagnostics Outlook, Teams,
# Microsoft 365. Application si elle est installée, sinon la page de Microsoft qui explique comment l'obtenir.
$GetHelpPage = 'https://support.microsoft.com/fr-fr/servicing/os/windows/docs/2026/03/microsoft-support-and-recovery-assistant-sara-command-line-utility-removal-from-windows'
function Start-MicrosoftGetHelp {
    if (Get-AppxPackage -Name 'Microsoft.GetHelp' -ErrorAction SilentlyContinue) { Start-Process 'ms-contact-support:'; return }
    Show-Toast 'Application Get Help absente (retirée avec les applications inutiles ?) : page Microsoft ouverte' 'warn'
    Start-Process $GetHelpPage
}

