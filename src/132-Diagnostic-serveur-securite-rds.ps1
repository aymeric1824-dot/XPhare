#region Diagnostic du serveur : sécurité, Bureau à distance (RDS), corrections du serveur
# Adresse IPv4 ou IPv6 d'un réseau privé (ou locale) : une tentative de connexion venue d'ailleurs vient d'Internet.
function Test-PrivateAddress([string]$Ip) {
    $Ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|127\.|169\.254\.|::1$|fe80:|f[cd][0-9a-f]{2}:|-$)' -or -not $Ip
}

function Get-DiagServerSecurity {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Arg, $Solution) Add-ServerRow $rows $Label $State $Detail $Fix $Arg $Solution }
    $sup = Get-ServerSupportEnd
    if ($sup.End) {
        $left = ($sup.End.Date - (Get-Date).Date).Days
        $state = if ($left -lt 0) { 'err' } elseif ($left -lt 365) { 'warn' } else { 'ok' }
        $detail = if ($left -lt 0) { '{0} : plus de correctifs de sécurité depuis le {1:dd/MM/yyyy}' -f $sup.Label, $sup.End } else { '{0} : supporté jusqu''au {1:dd/MM/yyyy}' -f $sup.Label, $sup.End }
        & $add 'Fin de support de Windows Server' $state $detail '' '' 'planifier la migration vers Windows Server 2022 ou 2025 avec le client (licences, matériel, rôles à déplacer)'
    }
    else { & $add 'Fin de support de Windows Server' 'warn' "$($sup.Label) : version non reconnue" '' '' 'vérifier la date de fin de support sur le site de Microsoft (cycle de vie de Windows Server)' }
    $reboot = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $reboot += 'Windows Update' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $reboot += 'composants Windows' }
    if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue).PendingFileRenameOperations) { $reboot += 'fichiers à remplacer' }
    if ($reboot.Count) { & $add 'Redémarrage en attente' 'warn' "En attente : $($reboot -join ', ') : les correctifs ne protègent qu'après le redémarrage" 'Reboot' '' 'redémarrer hors heures de travail, après avoir prévenu les utilisateurs' }
    else { & $add 'Redémarrage en attente' 'ok' 'Aucun' }
    $last = Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($last) {
        $days = ((Get-Date).Date - $last.InstalledOn.Date).Days
        $state = if ($days -gt 60) { 'err' } elseif ($days -gt 35) { 'warn' } else { 'ok' }
        & $add 'Correctifs de sécurité' $state ('Dernier correctif {0} installé le {1:dd/MM/yyyy} (il y a {2} jour(s))' -f $last.HotFixID, $last.InstalledOn, $days) '' '' 'installer les mises à jour hors heures de travail (Windows Update, ou sconfig option 6 sur Server Core), puis redémarrer'
    }
    Add-ServerPolicyRows $add
    Add-ServerLogonRows $add
    Add-ServerCertRows $add
    Add-ServerHardeningRows $add
    if (Get-Service NTDS -ErrorAction SilentlyContinue) { Add-ServerAdAccountRows $add }
    , $rows.ToArray()
}

# Réglages : verrouillage des comptes, NTLM, signature SMB, spouleur d'impression sur un contrôleur de domaine.
function Add-ServerPolicyRows($add) {
    $lock = @(& net.exe accounts 2>$null | Where-Object { $_ -match '(?i)lockout threshold|seuil de verrouillage' })
    $th = if ($lock.Count -and $lock[0] -match ':\s*(\S+)\s*$') { $Matches[1] } else { '' }
    if ($th -match '^\d+$' -and [int]$th -gt 0) { & $add 'Verrouillage des comptes' 'ok' "Après $th mauvais mot(s) de passe" }
    elseif ($th) { & $add 'Verrouillage des comptes' 'warn' 'Jamais : un mot de passe peut être deviné par essais répétés' '' '' 'régler un seuil (10 essais, 15 minutes) dans la stratégie de domaine par défaut (gpmc.msc) ou la stratégie locale (secpol.msc)' }
    $lm = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue).LmCompatibilityLevel
    if ($null -ne $lm -and $lm -lt 3) { & $add 'Authentification NTLM' 'err' "Niveau $lm : LM et NTLMv1 encore envoyés (mots de passe faciles à casser)" '' '' 'régler « Sécurité réseau : niveau d''authentification LAN Manager » sur « Envoyer uniquement les réponses NTLMv2 » (stratégie de domaine), après avoir vérifié les vieux appareils' }
    else { & $add 'Authentification NTLM' 'ok' $(if ($null -eq $lm) { 'Réglage par défaut (NTLMv2 seulement)' } else { "Niveau $lm (NTLMv2)" }) }
    $sign = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' -ErrorAction SilentlyContinue).RequireSecuritySignature
    if ($sign -eq 1) { & $add 'Signature SMB des partages' 'ok' 'Exigée' }
    else { & $add 'Signature SMB des partages' 'warn' 'Non exigée : les échanges avec les partages peuvent être interceptés et modifiés (relais NTLM)' 'SmbSigning' '' 'exiger la signature SMB, après avoir vérifié que les copieurs et NAS qui déposent sur les partages la gèrent' }
    $dc = Get-Service NTDS -ErrorAction SilentlyContinue
    $sp = Get-Service Spooler -ErrorAction SilentlyContinue
    if ($dc -and $sp -and "$($sp.Status)" -eq 'Running') {
        $shared = @(Get-CimInstance Win32_Printer -Filter 'Shared = TRUE' -ErrorAction SilentlyContinue)
        if ($shared.Count) { & $add 'Spouleur sur le contrôleur de domaine' 'ok' "Actif : ce contrôleur partage $($shared.Count) imprimante(s)" }
        else { & $add 'Spouleur sur le contrôleur de domaine' 'warn' 'Actif sans imprimante partagée : exposé à la faille PrintNightmare' 'DcSpoolerOff' '' 'désactiver le service d''impression sur les contrôleurs de domaine qui ne servent pas d''imprimantes' }
    }
}

# Bureau à distance ouvert et mots de passe refusés (journal Sécurité, 24 h) : beaucoup d'échecs venus d'Internet =
# attaque par force brute, le port 3389 est exposé.
function Add-ServerLogonRows($add) {
    $ts = Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue
    try { $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4625; StartTime = (Get-Date).AddDays(-1) } -MaxEvents 5000 -ErrorAction Stop) }
    catch {
        # Sans droits, Windows répond souvent « aucun événement » au lieu de « accès refusé » : le journal doit être lisible.
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*' -and (Get-WinEvent -ListLog Security -ErrorAction SilentlyContinue)) { & $add 'Connexions refusées (24 h)' 'ok' 'Aucune'; return }
        & $add 'Connexions refusées (24 h)' 'warn' $(if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { 'Journal Sécurité lisible en administrateur seulement' } else { "Journal Sécurité non lu : $($_.Exception.Message)" }) '' '' 'relancer l''analyse en administrateur pour voir les mots de passe refusés'; return
    }
    if (-not $ev.Count) { & $add 'Connexions refusées (24 h)' 'ok' 'Aucune'; return }
    $ips = @($ev | ForEach-Object { if ($_.Properties.Count -gt 19) { "$($_.Properties[19].Value)" } })
    $ext = @($ips | Where-Object { -not (Test-PrivateAddress $_) })
    $top = ($ext | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', '
    if ($ext.Count -ge 20) { & $add 'Connexions refusées (24 h)' 'err' "$($ev.Count) mot(s) de passe refusé(s), dont $($ext.Count) depuis Internet ($top) : attaque par force brute en cours$(if ($ts.fDenyTSConnections -eq 0) { ', Bureau à distance exposé' })" '' '' 'fermer le port 3389 sur la box ou le pare-feu, passer par un VPN ou une passerelle RDS, et activer le verrouillage des comptes' }
    elseif ($ev.Count -ge 50) { & $add 'Connexions refusées (24 h)' 'warn' "$($ev.Count) mot(s) de passe refusé(s) sur le réseau local : compte qui garde un ancien mot de passe (lecteur réseau, tâche, service) ou poste infecté" '' '' 'voir dans l''Observateur d''événements (Sécurité, 4625) le compte et le poste d''origine, puis corriger le mot de passe enregistré' }
    else { & $add 'Connexions refusées (24 h)' 'ok' "$($ev.Count) mot(s) de passe refusé(s)$(if ($top) { " (Internet : $top)" })" }
}

# Contrôleur de domaine : nombre d'administrateurs du domaine, groupe Administrateurs du schéma, compte krbtgt.
function Add-ServerAdAccountRows($add) {
    try {
        $root = [ADSI]'LDAP://RootDSE'
        $dn = "$($root.defaultNamingContext)"
        $domSid = (New-Object Security.Principal.SecurityIdentifier ([byte[]]([ADSI]"LDAP://$dn").objectSid.Value), 0).Value
        $da = @(([ADSI]"LDAP://<SID=$domSid-512>").member)
        & $add 'Administrateurs du domaine' $(if ($da.Count -gt 5) { 'warn' } else { 'ok' }) "$($da.Count) membre(s) directs$(if ($da.Count -gt 5) { ' : trop de comptes avec tous les droits sur le domaine' })" '' '' 'ne garder que les comptes d''administration nominatifs nécessaires (Utilisateurs et ordinateurs Active Directory)'
        $sa = @(@(try { ([ADSI]"LDAP://<SID=$domSid-518>").member } catch { }) | Where-Object { $_ })
        if ($sa.Count) { & $add 'Administrateurs du schéma' 'warn' "$($sa.Count) membre(s) : ce groupe doit rester vide hors modification du schéma" '' '' 'retirer les membres du groupe Administrateurs du schéma' }
        $k = [ADSI]"LDAP://CN=krbtgt,CN=Users,$dn"
        $set = [datetime]::FromFileTime($k.ConvertLargeIntegerToInt64($k.pwdLastSet.Value))
        $age = ((Get-Date).Date - $set.Date).Days
        & $add 'Compte krbtgt' $(if ($age -gt 365) { 'warn' } else { 'ok' }) ('Mot de passe changé le {0:dd/MM/yyyy} (il y a {1} jour(s))' -f $set, $age) '' '' 'changer le mot de passe du compte krbtgt deux fois, à 24 h d''intervalle (script New-KrbtgtKeys de Microsoft), après vérification de la réplication'
    }
    catch { & $add 'Comptes du domaine' 'warn' "Lecture impossible : $($_.Exception.Message)" '' '' 'relancer l''analyse avec un compte administrateur du domaine' }
}

function Get-DiagServerRds {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Arg, $Solution) Add-ServerRow $rows $Label $State $Detail $Fix $Arg $Solution }
    $ts = Get-CimInstance -Namespace 'root/cimv2/TerminalServices' -ClassName Win32_TerminalServiceSetting -ErrorAction SilentlyContinue
    if ($ts -and $ts.TerminalServerMode -eq 1) { Add-ServerRdsLicenseRows $add $ts }
    else { & $add 'Hôte de session Bureau à distance' 'ok' 'Non installé : administration à distance seulement (2 connexions à la fois)' }
    if (Get-Service TermServLicensing -ErrorAction SilentlyContinue) {
        $packs = @(Get-CimInstance Win32_TSLicenseKeyPack -ErrorAction SilentlyContinue | Where-Object { $_.TotalLicenses -gt 0 -and $_.TotalLicenses -lt 4294967295 })
        $free = ($packs | Measure-Object AvailableLicenses -Sum).Sum
        if (-not $packs.Count) { & $add 'Licences installées (CAL)' 'err' 'Aucune licence d''accès client installée sur ce serveur de licences' 'RdsLicensingOpen' '' 'installer les licences d''accès client (Gestionnaire de licences des services Bureau à distance, licmgr.exe)' }
        else { & $add 'Licences installées (CAL)' $(if ($free -gt 0) { 'ok' } else { 'warn' }) ("$($packs.Count) lot(s), $free licence(s) libre(s) sur $(($packs | Measure-Object TotalLicenses -Sum).Sum)") 'RdsLicensingOpen' '' 'commander des licences supplémentaires, ou récupérer celles des appareils qui ne se connectent plus (licmgr.exe)' }
    }
    $sessions = @(ConvertFrom-QuserOutput @(& quser.exe 2>$null))
    $old = @($sessions | Where-Object { $_.Disconnected -and $_.IdleMinutes -ge 1440 })
    if ($old.Count) { & $add 'Sessions abandonnées' 'warn' "$($old.Count) session(s) déconnectée(s) et inactive(s) depuis plus de 24 h ($(($old | ForEach-Object { $_.User }) -join ', ')) : mémoire et licences occupées, fichiers verrouillés" 'RdsLogoffDisconnected' '' 'fermer ces sessions (le travail non enregistré y est perdu), et régler une limite de session déconnectée par stratégie' }
    else { & $add 'Sessions' 'ok' "$($sessions.Count) session(s) ouverte(s), $(@($sessions | Where-Object { $_.Disconnected }).Count) déconnectée(s)" }
    Add-ServerProfileRows $add
    Add-ServerRdpCertRows $add
    , $rows.ToArray()
}

# Hôte de session : mode de licence, serveur de licences, délai de grâce, refus de licence (journal Système, 7 jours).
function Add-ServerRdsLicenseRows($add, $Ts) {
    $mode = @{ 2 = 'par appareil'; 4 = 'par utilisateur' }[[int]$Ts.LicensingType]
    $servers = @(@(try { (Invoke-CimMethod -InputObject $Ts -MethodName GetSpecifiedLicenseServerList -ErrorAction Stop).SpecifiedLSList } catch { }) | Where-Object { $_ })
    $grace = try { (Invoke-CimMethod -InputObject $Ts -MethodName GetGracePeriodDays -ErrorAction Stop).DaysLeft } catch { $null }
    if (-not $mode -or -not $servers.Count) {
        $why = @($(if (-not $mode) { 'mode de licence non configuré' }), $(if (-not $servers.Count) { 'aucun serveur de licences indiqué' }) | Where-Object { $_ }) -join ', '
        & $add 'Licences Bureau à distance' 'err' "$why$(if ($null -ne $grace) { " · délai de grâce : $grace jour(s) restant(s)" }) : les connexions seront refusées à la fin du délai" 'RdsLicensingOpen' '' 'régler le mode (par utilisateur ou par appareil) et le serveur de licences : stratégie « Services Bureau à distance › Licences », ou Gestionnaire de serveur › Services Bureau à distance › Propriétés du déploiement'
    }
    else { & $add 'Licences Bureau à distance' 'ok' "Mode $mode, serveur de licences : $($servers -join ', ')" }
    $refused = @(Get-DiagEvents 'System' -Provider 'Microsoft-Windows-TerminalServices-RemoteConnectionManager' -Id 1128, 1129, 1130 -Days 7)
    if ($refused.Count) { & $add 'Serveur de licences joignable' 'err' "$($refused.Count) refus ou erreur de licence en 7 jours (événement $($refused[0].Id)) : serveur de licences injoignable ou sans licence" 'RdsLicensingOpen' '' 'vérifier que le serveur de licences est démarré, activé et joignable (port 135 et RPC), puis lancer le diagnostic des licences' }
}

# Profils : profils temporaires (1511, 1515), FSLogix (service et erreurs), sur 7 jours.
function Add-ServerProfileRows($add) {
    $tmp = @(Get-DiagEvents 'Application' -Provider 'Microsoft-Windows-User Profiles Service' -Id 1511, 1515 -Days 7)
    if ($tmp.Count) { & $add 'Profils temporaires' 'err' "$($tmp.Count) ouverture(s) de session avec un profil temporaire en 7 jours : les fichiers de ces sessions sont perdus à la déconnexion" '' '' 'Session et compte › profil temporaire : corriger l''entrée .bak du profil dans le registre (ProfileList), ou le disque de profil verrouillé' }
    else { & $add 'Profils temporaires' 'ok' 'Aucun en 7 jours' }
    $fsl = Get-Service frxsvc -ErrorAction SilentlyContinue
    if (-not $fsl) { return }
    $err = @(Get-DiagEvents 'Microsoft-FSLogix-Apps/Operational' -Level 2 -Days 7)
    if ("$($fsl.Status)" -ne 'Running') { & $add 'Profils FSLogix' 'err' 'Service FSLogix arrêté : les profils ne sont plus chargés' 'ServiceRestart' 'frxsvc' 'démarrer le service FSLogix, puis vérifier l''accès au partage des profils' }
    elseif ($err.Count) { & $add 'Profils FSLogix' 'warn' "$($err.Count) erreur(s) en 7 jours : $(("$($err[0].Message)" -split '\r?\n')[0])" '' '' 'vérifier le partage des profils (place libre, droits), et les fichiers VHDX verrouillés par une session restée ouverte' }
    else { & $add 'Profils FSLogix' 'ok' 'Service démarré, aucune erreur en 7 jours' }
}

# Certificat du Bureau à distance : un certificat d'autorité (pas l'auto-signé, renouvelé seul) qui expire bloque les connexions.
function Add-ServerRdpCertRows($add) {
    $gs = Get-CimInstance -Namespace 'root/cimv2/TerminalServices' -ClassName Win32_TSGeneralSetting -Filter "TerminalName = 'RDP-Tcp'" -ErrorAction SilentlyContinue
    $hash = "$($gs.SSLCertificateSHA1Hash)"
    if (-not $hash) { return }
    $c = @(Get-ChildItem 'Cert:\LocalMachine\My', 'Cert:\LocalMachine\Remote Desktop' -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $hash })[0]
    if (-not $c -or $c.Subject -eq $c.Issuer) { return }
    $left = ($c.NotAfter.Date - (Get-Date).Date).Days
    & $add 'Certificat du Bureau à distance' $(if ($left -lt 0) { 'err' } elseif ($left -lt 30) { 'warn' } else { 'ok' }) ('{0}, expire le {1:dd/MM/yyyy}' -f $c.Subject, $c.NotAfter) '' '' 'renouveler le certificat (autorité interne ou fournisseur) puis le choisir dans les propriétés du déploiement RDS'
}

# --- Corrections du serveur (scripts administrateur) ---
# Services des rôles arrêtés alors qu'ils démarrent avec Windows : démarrés, puis vérifiés.
$RoleServicesStartScript = "`$names = $((@(Get-ServerRoleTable | ForEach-Object { $_.Services }) | Sort-Object -Unique | ForEach-Object { "'$_'" }) -join ', ')`r`n" + @'
$stopped = @(Get-CimInstance Win32_Service | Where-Object { $_.Name -in $names -and $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' })
if (-not $stopped.Count) { Write-Host 'Tous les services des rôles tournent'; exit 10 }
foreach ($s in $stopped) { try { Start-Service -Name $s.Name -ErrorAction Stop; Write-Host "Démarré : $($s.DisplayName)" } catch { Write-Host "$($s.DisplayName) : $($_.Exception.Message)" } }
Start-Sleep -Seconds 5
$still = @(Get-CimInstance Win32_Service | Where-Object { $_.Name -in $names -and $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' })
if ($still.Count) { throw "Ne restent pas démarrés : $(($still | ForEach-Object DisplayName) -join ', ') (voir le journal Système)" }
'@
# Clichés instantanés (VSS) : services relancés s'ils tournent (jamais pendant une sauvegarde : question posée avant).
$BackupBusyCheck = @'
if ("$((Get-Service wbengine -ErrorAction SilentlyContinue).Status)" -eq 'Running' -or (Get-Process VeeamAgent -ErrorAction SilentlyContinue)) { throw 'Une sauvegarde est en cours (Sauvegarde Windows Server ou Veeam) : relancer la correction après la fin' }

'@
$VssRestartScript = $BackupBusyCheck + @'
$done = @()
foreach ($n in 'VSS', 'swprv') { $s = Get-Service -Name $n -ErrorAction SilentlyContinue; if ($s -and $s.Status -eq 'Running') { Restart-Service -Name $n -Force; $done += $s.DisplayName } }
if (-not $done.Count) { Write-Host 'Services de clichés instantanés à l''arrêt : ils repartent seuls à la prochaine sauvegarde'; exit 10 }
Write-Host "Redémarrés : $($done -join ', ')"
'@
# Service qui porte un enregistreur VSS en échec : redémarré (l'enregistreur redevient stable).
$VssWriterResetScript = $BackupBusyCheck + $ServiceFindScript + @'
Write-Host "Redémarrage de $($s.DisplayName)…"
Restart-Service -Name $s.Name -Force
Start-Sleep -Seconds 5
if ((Get-Service -Name $s.Name).Status -ne 'Running') { throw "Le service $($s.DisplayName) ne redémarre pas" }
'@
$AdReplSyncScript = @'
$out = @(& repadmin.exe /syncall /AdeP 2>&1)
$out | Select-Object -Last 3 | ForEach-Object { Write-Host "$_" }
if ($LASTEXITCODE) { throw "La réplication forcée a échoué (repadmin, code $LASTEXITCODE) : voir repadmin /showrepl" }
'@
$IisPoolStartScript = @'
& (Join-Path $env:windir 'System32\inetsrv\appcmd.exe') start apppool "/apppool.name:$FixArg"
if ($LASTEXITCODE) { throw "Le pool $FixArg ne démarre pas (appcmd, code $LASTEXITCODE) : voir le journal Système (WAS)" }
'@
$IisSiteStartScript = @'
& (Join-Path $env:windir 'System32\inetsrv\appcmd.exe') start site "/site.name:$FixArg"
if ($LASTEXITCODE) { throw "Le site $FixArg ne démarre pas (appcmd, code $LASTEXITCODE) : port déjà pris ou pool arrêté" }
'@
$SmbSigningScript = @'
if ((Get-SmbServerConfiguration).RequireSecuritySignature) { Write-Host 'Signature SMB déjà exigée'; exit 10 }
Set-SmbServerConfiguration -RequireSecuritySignature $true -Force -ErrorAction Stop
Write-Host 'Signature SMB exigée pour les partages'
'@
$DcSpoolerOffScript = @'
Stop-Service -Name Spooler -Force
Set-Service -Name Spooler -StartupType Disabled
Write-Host 'Service d''impression arrêté et désactivé (réversible : Annuler la correction)'
'@
# Sessions déconnectées et inactives depuis plus de 24 h : fermées (question posée avant : travail non enregistré perdu).
$RdsLogoffScript = "function ConvertFrom-QuserOutput {`r`n$((Get-Item function:ConvertFrom-QuserOutput).Definition)`r`n}`r`n" + @'
$old = @(ConvertFrom-QuserOutput @(& quser.exe 2>$null) | Where-Object { $_.Disconnected -and $_.IdleMinutes -ge 1440 })
if (-not $old.Count) { Write-Host 'Aucune session déconnectée depuis plus de 24 h'; exit 10 }
$fail = 0
foreach ($s in $old) { & logoff.exe $s.Id; if ($LASTEXITCODE) { $fail++; Write-Host "Échec de fermeture : $($s.User) (code $LASTEXITCODE)" } else { Write-Host "Session fermée : $($s.User)" } }
if ($fail) { throw "$fail session(s) sur $($old.Count) non fermée(s)" }
'@
#endregion
