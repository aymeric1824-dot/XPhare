#region Diagnostic du serveur (Windows Server 2016, 2019, 2022, 2025)
# Thèmes affichés sur un serveur seulement ($IsServer) : rôles et services clés, sauvegarde et stockage, sécurité du
# serveur, Bureau à distance (RDS). Analyses en lecture seule ; chaque correction risquée pose sa question, même dans
# « Tout corriger » ou une réparation automatique (KeepConfirm, posé pour toutes les corrections avec question).

# Rôles reconnus par leurs services (sans droits, sans le module ServerManager). Detect : service présent, ou
# « ::share » (partage de fichiers hors partages d'administration), « ::printer » (imprimante partagée).
function Get-ServerRoleTable {
    @(
        @{ Key = 'AD'; Label = 'Active Directory (contrôleur de domaine)'; Detect = 'NTDS'; Services = 'NTDS', 'Netlogon', 'kdc', 'DFSR', 'NtFrs', 'W32Time', 'ADWS' }
        @{ Key = 'DNS'; Label = 'Serveur DNS'; Detect = 'DNS'; Services = @('DNS') }
        @{ Key = 'DHCP'; Label = 'Serveur DHCP'; Detect = 'DHCPServer'; Services = @('DHCPServer') }
        @{ Key = 'File'; Label = 'Serveur de fichiers'; Detect = '::share'; Services = 'LanmanServer', 'SrmSvc' }
        @{ Key = 'Print'; Label = 'Serveur d''impression'; Detect = '::printer'; Services = @('Spooler') }
        @{ Key = 'IIS'; Label = 'Serveur web (IIS)'; Detect = 'W3SVC'; Services = 'W3SVC', 'WAS' }
        @{ Key = 'HyperV'; Label = 'Hyper-V'; Detect = 'vmms'; Services = @('vmms') }
        @{ Key = 'RdsLic'; Label = 'Licences Bureau à distance'; Detect = 'TermServLicensing'; Services = @('TermServLicensing') }
        @{ Key = 'RdsCb'; Label = 'Service Broker Bureau à distance'; Detect = 'Tssdis'; Services = @('Tssdis') }
        @{ Key = 'RdsGw'; Label = 'Passerelle Bureau à distance'; Detect = 'TSGateway'; Services = @('TSGateway') }
        @{ Key = 'Wsus'; Label = 'WSUS (mises à jour du parc)'; Detect = 'WsusService'; Services = @('WsusService') }
        @{ Key = 'Nps'; Label = 'Serveur NPS (RADIUS)'; Detect = 'IAS'; Services = @('IAS') }
        @{ Key = 'Ca'; Label = 'Autorité de certification'; Detect = 'CertSvc'; Services = @('CertSvc') }
    )
}

# Service qui porte un enregistreur VSS (writer) : le redémarrer remet l'enregistreur en état stable.
function Get-VssWriterService([string]$Writer) {
    $map = @{ 'SqlServerWriter' = 'SQLWriter'; 'WMI Writer' = 'Winmgmt'; 'IIS Config Writer' = 'AppHostSvc'; 'IIS Metabase Writer' = 'IISADMIN'
              'Microsoft Hyper-V VSS Writer' = 'vmms'; 'DFS Replication service writer' = 'DFSR'; 'Dhcp Jet Writer' = 'DHCPServer'
              'Certificate Authority' = 'CertSvc'; 'NTDS' = 'NTDS'; 'Registry Writer' = 'VSS'; 'COM+ REGDB Writer' = 'VSS'; 'System Writer' = 'CryptSvc'
              'ASR Writer' = 'VSS'; 'Shadow Copy Optimization Writer' = 'VSS'; 'BITS Writer' = 'BITS'; 'WIDWriter' = 'WIDWriter'
              'TermServLicensing' = 'TermServLicensing'; 'FRS Writer' = 'NtFrs'; 'Microsoft Exchange Writer' = 'MSExchangeIS' }
    $map[$Writer]
}

# Sortie de « vssadmin list writers » (anglais ou français) : nom, état ([1] stable), dernière erreur, en échec ou non.
function ConvertFrom-VssWriters([string[]]$Lines) {
    $out = New-Object System.Collections.ArrayList
    $cur = $null; $afterState = $false
    foreach ($l in $Lines) {
        if ($l -match "^\S.*'(.+)'\s*$") { $cur = [pscustomobject]@{ Name = $Matches[1]; State = 0; Error = ''; Failed = $false }; [void]$out.Add($cur); $afterState = $false; continue }
        if (-not $cur) { continue }
        if ($l -match '\[(\d+)\]') { $cur.State = [int]$Matches[1]; $afterState = $true; continue }
        if ($afterState -and $l -match ':\s*(.+?)\s*$') { $cur.Error = $Matches[1]; $afterState = $false }
    }
    foreach ($w in $out) { $w.Failed = ($w.State -notin 1, 5) -or ($w.Error -and $w.Error -notmatch '(?i)no error|aucune erreur|pas d.erreur') }
    @($out)
}

# Sortie de « quser » (anglais ou français) : utilisateur, n° de session, déconnectée ou non, inactivité en minutes.
function ConvertFrom-QuserOutput([string[]]$Lines) {
    @(foreach ($l in @($Lines | Select-Object -Skip 1)) {
        if ($l -notmatch '^\s*>?(?<user>\S+)\s+(?:(?<sess>\S+)\s+)?(?<id>\d+)\s+(?<state>\S+)\s+(?<idle>\S+)\s+(?<logon>\S.*)$') { continue }
        $idle = "$($Matches.idle)"
        $user = $Matches.user; $id = [int]$Matches.id; $disc = "$($Matches.state)" -match '(?i)^(disc|d.{1,2}co)'
        $min = if ($idle -match '^(\d+)\+(\d+):(\d+)$') { [int]$Matches[1] * 1440 + [int]$Matches[2] * 60 + [int]$Matches[3] }
               elseif ($idle -match '^(\d+):(\d+)$') { [int]$Matches[1] * 60 + [int]$Matches[2] }
               elseif ($idle -match '^\d+$') { [int]$idle }
               else { 0 }
        [pscustomobject]@{ User = $user; Id = $id; Disconnected = $disc; IdleMinutes = $min }
    })
}

# Sortie CSV de « repadmin /showrepl /csv » lue par position (en-têtes traduits selon la langue) : partenaire, contexte,
# échecs, dernière réussite, dernier code d'erreur.
function ConvertFrom-RepadminCsv([string[]]$Lines) {
    @(foreach ($l in $Lines) {
        $c = @($l -split ',(?=(?:[^"]*"[^"]*")*[^"]*$)' | ForEach-Object { $_.Trim('"') })
        if ($c.Count -lt 11 -or $c[7] -notmatch '^\d+$') { continue }
        $ok = [datetime]::MinValue
        [void][datetime]::TryParse($c[9], [ref]$ok)
        [pscustomobject]@{ Source = $c[5]; Context = $c[3]; Failures = [int]$c[7]; LastSuccess = $ok; Status = $c[10] }
    })
}

# Rôles détectés sur ce serveur (entrées de Get-ServerRoleTable), d'après les services, partages et imprimantes.
function Get-ServerDetectedRoles($ByName) {
    $shares = @(Get-CimInstance Win32_Share -ErrorAction SilentlyContinue | Where-Object { $_.Type -eq 0 -and $_.Name -notmatch '\$$' -and $_.Name -notin 'SYSVOL', 'NETLOGON' })
    $printers = @(Get-CimInstance Win32_Printer -Filter 'Shared = TRUE' -ErrorAction SilentlyContinue)
    @(foreach ($r in Get-ServerRoleTable) {
        $hit = switch ($r.Detect) { '::share' { $shares.Count -gt 0 } '::printer' { $printers.Count -gt 0 } default { $ByName.ContainsKey($r.Detect) } }
        if ($hit) { $r }
    })
}

# Ligne de diagnostic avec cible (FixArg) et solution écrite (point à régler seulement), ajoutée à la liste.
function Add-ServerRow($Rows, $Label, $State, $Detail, $Fix, $Arg, $Solution) {
    $r = New-DiagRow $Label $State $Detail $(if ($State -ne 'ok') { $Fix })
    if ($Arg -and $State -ne 'ok') { $r | Add-Member NoteProperty FixArg "$Arg" }
    if ($Solution -and $State -ne 'ok') { $r | Add-Member NoteProperty Solution "$Solution" }
    [void]$Rows.Add($r)
}

function Get-DiagServerRoles {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Arg, $Solution) Add-ServerRow $rows $Label $State $Detail $Fix $Arg $Solution }
    $byName = @{}
    foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) { $byName[$s.Name] = $s }
    $roles = @(Get-ServerDetectedRoles $byName)
    # Services en démarrage différé : encore arrêtés dans les minutes qui suivent le démarrage, sans être en panne.
    $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
    $justBooted = $boot -and ((Get-Date) - $boot).TotalMinutes -lt 10
    if (-not $roles.Count) { & $add 'Rôles du serveur' 'ok' 'Aucun rôle reconnu (Active Directory, DNS, DHCP, fichiers, impression, IIS, Hyper-V, Bureau à distance)' }
    foreach ($r in $roles) {
        $bad = @(foreach ($n in $r.Services) { $s = $byName[$n]; if ($s -and $s.StartMode -eq 'Auto' -and $s.State -ne 'Running' -and -not ($s.DelayedAutoStart -and $justBooted)) { $s } })
        $run = @(foreach ($n in $r.Services) { $s = $byName[$n]; if ($s -and $s.State -eq 'Running') { $s.DisplayName } })
        if ($bad.Count -eq 1) { & $add $r.Label 'err' "Service « $($bad[0].DisplayName) » arrêté (démarrage automatique)" 'ServiceRestart' $bad[0].Name }
        elseif ($bad.Count) { & $add $r.Label 'err' "Services arrêtés : $(($bad | ForEach-Object DisplayName) -join ', ')" 'RoleServicesStart' }
        else { & $add $r.Label 'ok' "Services démarrés : $($run -join ', ')" }
    }
    $keys = @($roles | ForEach-Object { $_.Key })
    if ('AD' -in $keys) { Add-ServerAdRows $add }
    if ('DNS' -in $keys) { Add-ServerDnsRows $add ('AD' -in $keys) }
    if ('DHCP' -in $keys) { Add-ServerDhcpRows $add }
    if ('Print' -in $keys) { Add-ServerPrintRows $add }
    if ('IIS' -in $keys) { Add-ServerIisRows $add }
    if ('HyperV' -in $keys) { Add-ServerHyperVRows $add }
    , $rows.ToArray()
}

# Contrôleur de domaine : réplication, partages SYSVOL et NETLOGON, réplication de SYSVOL (DFSR), source de l'heure.
function Add-ServerAdRows($add) {
    if (-not (Get-Command repadmin.exe -ErrorAction SilentlyContinue)) { & $add 'Réplication Active Directory' 'warn' 'repadmin introuvable (outils AD absents)' '' '' 'installer les outils d''administration AD DS (RSAT-ADDS) puis relancer l''analyse' }
    else {
        $links = @(ConvertFrom-RepadminCsv @(& repadmin.exe /showrepl localhost /csv 2>$null))
        $failed = @($links | Where-Object { $_.Failures -gt 0 -or ($_.LastSuccess -gt [datetime]::MinValue -and $_.LastSuccess -lt (Get-Date).AddDays(-1)) })
        if (-not $links.Count) { & $add 'Réplication Active Directory' 'ok' 'Aucun partenaire de réplication (seul contrôleur du domaine, ou lecture en administrateur seulement)' }
        elseif ($failed.Count) {
            $src = @($failed | ForEach-Object { $_.Source } | Sort-Object -Unique)
            & $add 'Réplication Active Directory' 'err' "$($failed.Count) lien(s) en échec ou sans réussite depuis 24 h (depuis $($src -join ', ')) · dernier code : $($failed[0].Status)" 'AdReplSync' '' 'vérifier que les autres contrôleurs répondent (réseau, DNS, heure), puis forcer la réplication ; si l''échec dure plus de 60 jours, faire appel au niveau 2 (objets persistants)'
        }
        else { & $add 'Réplication Active Directory' 'ok' "$($links.Count) lien(s) répliqué(s) sans erreur" }
    }
    $shares = @(Get-CimInstance Win32_Share -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $miss = @('SYSVOL', 'NETLOGON' | Where-Object { $_ -notin $shares })
    if ($miss.Count) { & $add 'Partages SYSVOL et NETLOGON' 'err' "Absents : $($miss -join ', ') : les stratégies de groupe et scripts de connexion ne sont plus distribués" 'ServiceRestart' 'Netlogon' 'redémarrer le service Netlogon ; s''ils ne reviennent pas, voir les événements DFS Replication (4012, 2213)' }
    else { & $add 'Partages SYSVOL et NETLOGON' 'ok' 'Présents' }
    # Arrêt de la réplication (2213, 4012) ignoré si une reprise (2214, 4602) a eu lieu depuis.
    $dfsr = @(Get-DiagEvents 'DFS Replication' -Id 2213, 4012, 2214, 4602, 5002, 5008, 5014 -Days 7 | Sort-Object TimeCreated -Descending)
    $resumed = @($dfsr | Where-Object { $_.Id -in 2214, 4602 })[0]
    $stop = @($dfsr | Where-Object { $_.Id -in 2213, 4012 -and -not ($resumed -and $resumed.TimeCreated -gt $_.TimeCreated) })
    $conn = @($dfsr | Where-Object { $_.Id -in 5002, 5008, 5014 })
    if ($stop.Count) { & $add 'Réplication de SYSVOL (DFSR)' 'err' "Réplication arrêtée (événement $($stop[0].Id))" '' '' '2213 : reprendre la réplication avec la commande wmic indiquée dans l''événement ; 4012 : arrêt trop long, restauration de SYSVOL à faire par le niveau 2' }
    elseif ($conn.Count) { & $add 'Réplication de SYSVOL (DFSR)' 'warn' "$($conn.Count) erreur(s) de connexion avec un partenaire en 7 jours" '' '' 'vérifier le réseau et le DNS entre les contrôleurs du domaine' }
    else { & $add 'Réplication de SYSVOL (DFSR)' 'ok' 'Aucune erreur en 7 jours' }
    $src = "$(& w32tm.exe /query /source 2>$null)".Trim()
    if ($src -match '(?i)local cmos|free-running|horloge') { & $add 'Heure du contrôleur' 'warn' "Source : $src : l'heure du domaine dérive (Kerberos refuse les connexions au-delà de 5 min d'écart)" 'TimeSync' '' 'sur le contrôleur PDC, régler une source externe (w32tm /config /manualpeerlist:"0.fr.pool.ntp.org" /syncfromflags:manual /reliable:yes /update) ; sur les autres, synchronisation sur la hiérarchie du domaine' }
    elseif ($src) { & $add 'Heure du contrôleur' 'ok' "Source : $src" }
}

# DNS : résolution d'un nom Internet par ce serveur (redirecteurs), et du domaine (enregistrements des contrôleurs).
function Add-ServerDnsRows($add, [bool]$IsDc) {
    try { Resolve-DnsName 'www.microsoft.com' -Server 127.0.0.1 -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | Out-Null; & $add 'Résolution DNS Internet' 'ok' 'Les noms Internet sont résolus par ce serveur' }
    catch { & $add 'Résolution DNS Internet' 'err' "Ce serveur DNS ne résout pas les noms Internet : $($_.Exception.Message)" '' '' 'vérifier les redirecteurs (Gestionnaire DNS › serveur › Propriétés › Redirecteurs) et l''accès Internet du serveur' }
    if (-not $IsDc) { return }
    $dom = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).Domain
    try { Resolve-DnsName "_ldap._tcp.dc._msdcs.$dom" -Server 127.0.0.1 -Type SRV -DnsOnly -QuickTimeout -ErrorAction Stop | Out-Null; & $add 'Enregistrements du domaine' 'ok' "Contrôleurs de $dom trouvés dans le DNS" }
    catch { & $add 'Enregistrements du domaine' 'err' "Enregistrements des contrôleurs de $dom absents : les postes ne trouvent plus le domaine" 'ServiceRestart' 'Netlogon' 'redémarrer Netlogon (il réenregistre ses entrées DNS), puis vérifier la zone _msdcs dans le Gestionnaire DNS' }
}

# DHCP : remplissage de chaque étendue (module DhcpServer, administrateur).
function Add-ServerDhcpRows($add) {
    if (-not (Get-Command Get-DhcpServerv4ScopeStatistics -ErrorAction SilentlyContinue)) { & $add 'Étendues DHCP' 'warn' 'Module DhcpServer absent : étendues non lues' '' '' 'ouvrir la console DHCP (dhcpmgmt.msc) et vérifier le remplissage des étendues'; return }
    try {
        $st = @(Get-DhcpServerv4ScopeStatistics -ErrorAction Stop)
        $full = @($st | Where-Object { $_.PercentageInUse -ge 85 })
        if (-not $st.Count) { & $add 'Étendues DHCP' 'warn' 'Aucune étendue IPv4' '' '' 'créer ou activer une étendue dans la console DHCP' }
        elseif ($full.Count) {
            $worst = ($full | Sort-Object PercentageInUse -Descending | ForEach-Object { '{0} : {1:N0} % ({2} libres)' -f $_.ScopeId, $_.PercentageInUse, $_.Free }) -join ' · '
            $state = if (@($full | Where-Object { $_.PercentageInUse -ge 95 }).Count) { 'err' } else { 'warn' }
            & $add 'Étendues DHCP' $state "Presque pleines : $worst" '' '' 'agrandir la plage d''adresses ou réduire la durée du bail (console DHCP › Étendue › Propriétés) ; les nouveaux appareils n''obtiendront plus d''adresse'
        }
        else { & $add 'Étendues DHCP' 'ok' "$($st.Count) étendue(s), toutes remplies à moins de 85 %" }
    }
    catch { & $add 'Étendues DHCP' 'warn' "Lecture impossible : $($_.Exception.Message)" '' '' 'relancer l''analyse en administrateur' }
}

# Impression : imprimantes partagées en erreur ou hors ligne.
function Add-ServerPrintRows($add) {
    $bad = @(Get-CimInstance Win32_Printer -Filter 'Shared = TRUE' -ErrorAction SilentlyContinue | Where-Object { $_.WorkOffline -or $_.PrinterStatus -in 1, 2, 7 -or $_.DetectedErrorState -in 4, 5, 6, 7, 8, 9 })
    if ($bad.Count) { & $add 'Imprimantes partagées' 'warn' "En erreur ou hors ligne : $(($bad | ForEach-Object { $_.Name }) -join ', ')" 'Spooler' '' 'vérifier l''imprimante (papier, réseau) ; débloquer la file supprime les travaux en attente de tous les utilisateurs' }
    else { & $add 'Imprimantes partagées' 'ok' 'Aucune en erreur' }
}

# IIS : pools d'applications et sites arrêtés (appcmd, administrateur).
function Add-ServerIisRows($add) {
    $appcmd = Join-Path $env:windir 'System32\inetsrv\appcmd.exe'
    if (-not (Test-Path -LiteralPath $appcmd)) { return }
    foreach ($kind in @(@('apppool', 'Pool d''applications IIS', 'IisPoolStart'), @('site', 'Site IIS', 'IisSiteStart'))) {
        foreach ($l in @(& $appcmd list $kind[0] /state:Stopped 2>$null)) {
            if ($l -match '"([^"]+)"') { & $add "$($kind[1]) « $($Matches[1]) »" 'warn' 'Arrêté : le site ou l''application ne répond plus' $kind[2] $Matches[1] 'le démarrer ; s''il s''arrête encore, voir les erreurs WAS dans le journal Système (compte du pool, mot de passe expiré)' }
        }
    }
}

# Hyper-V : machines arrêtées qui devraient tourner, points de contrôle anciens, réplication.
function Add-ServerHyperVRows($add) {
    if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) { return }
    try { $vms = @(Get-VM -ErrorAction Stop) } catch { & $add 'Machines virtuelles' 'warn' "Lecture impossible : $($_.Exception.Message)" '' '' 'relancer l''analyse en administrateur'; return }
    $off = @($vms | Where-Object { "$($_.State)" -ne 'Running' -and "$($_.AutomaticStartAction)" -eq 'Start' })
    if ($off.Count) { & $add 'Machines virtuelles' 'warn' "Arrêtées alors qu'elles démarrent avec l'hôte : $(($off | ForEach-Object { $_.Name }) -join ', ')" '' '' 'les démarrer dans le Gestionnaire Hyper-V si elles doivent tourner (sinon régler « Action de démarrage automatique » sur « Ne rien faire »)' }
    else { & $add 'Machines virtuelles' 'ok' "$($vms.Count) machine(s) : $(@($vms | Where-Object { "$($_.State)" -eq 'Running' }).Count) en marche" }
    $old = @(if ($vms.Count) { Get-VMSnapshot -VM $vms -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -lt (Get-Date).AddDays(-7) } })
    if ($old.Count) { & $add 'Points de contrôle Hyper-V' 'warn' "$($old.Count) point(s) de contrôle de plus de 7 jours ($(($old | ForEach-Object { $_.VMName } | Sort-Object -Unique) -join ', ')) : disques qui grossissent, performances et sauvegardes dégradées" '' '' 'supprimer les points de contrôle devenus inutiles dans le Gestionnaire Hyper-V (les disques sont fusionnés), après accord du client' }
    else { & $add 'Points de contrôle Hyper-V' 'ok' 'Aucun point de contrôle ancien' }
    $repl = @(Get-VMReplication -ErrorAction SilentlyContinue | Where-Object { "$($_.Health)" -ne 'Normal' })
    if ($repl.Count) { & $add 'Réplication Hyper-V' 'err' "En défaut : $(($repl | ForEach-Object { "$($_.VMName) ($($_.Health))" }) -join ', ')" '' '' 'Gestionnaire Hyper-V › machine › Réplication › Afficher l''intégrité, puis reprendre ou resynchroniser' }
}

# Sauvegarde et stockage : sauvegarde Windows Server ou Veeam, autre logiciel, enregistreurs VSS, volumes, disques,
# RAID et espaces de stockage, quotas.
function Get-DiagServerBackup {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Arg, $Solution) Add-ServerRow $rows $Label $State $Detail $Fix $Arg $Solution }
    $any = [int](Add-ServerWbRows $add) + [int](Add-ServerVeeamRows $add)
    $other = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match '(?i)acronis|altaro|arcserve|backup exec|cohesity|datto|nakivo|rubrik|commvault|uranium|cobian|iperius|active backup' })
    if ($other.Count) {
        $any++
        $state = if (@($other | Where-Object { "$($_.Status)" -eq 'Running' }).Count) { 'ok' } else { 'warn' }
        & $add 'Autre logiciel de sauvegarde' $state "$(($other | ForEach-Object { $_.DisplayName } | Sort-Object -Unique) -join ', ') : vérifier les dernières sauvegardes dans sa console" '' '' 'ouvrir la console du logiciel et contrôler la date et le résultat de la dernière sauvegarde'
    }
    if (-not $any) { & $add 'Sauvegarde du serveur' 'err' 'Aucune sauvegarde détectée (Sauvegarde Windows Server, Veeam ou autre logiciel)' '' '' 'mettre en place une sauvegarde (Sauvegarde Windows Server : wbadmin.msc, ou le logiciel prévu au contrat), avec une copie hors du serveur' }
    Add-ServerVssRows $add
    Add-ServerVolumeRows $add
    Add-ServerIisLogRows $add
    Add-ServerDiskRows $add
    , $rows.ToArray()
}

# Sauvegarde Windows Server : dernière réussite, dernier résultat. Renvoie 1 si une sauvegarde est configurée.
function Add-ServerWbRows($add) {
    if (-not (Get-Command Get-WBSummary -ErrorAction SilentlyContinue)) { return 0 }
    try { $s = Get-WBSummary -ErrorAction Stop } catch { & $add 'Sauvegarde Windows Server' 'warn' "Lecture impossible : $($_.Exception.Message)" '' '' 'relancer l''analyse en administrateur'; return 1 }
    $policy = Get-WBPolicy -ErrorAction SilentlyContinue
    $last = $s.LastSuccessfulBackupTime
    $done = $last -and $last.Year -gt 2000
    if (-not $policy -and -not $done) { return 0 }
    $age = if ($done) { ((Get-Date) - $last).TotalDays } else { 999 }
    $state = if ($age -gt 3 -or $s.LastBackupResultHR -ne 0) { 'err' } elseif ($age -gt 1.5) { 'warn' } else { 'ok' }
    $detail = if ($done) { 'Dernière réussite le {0:dd/MM/yyyy HH:mm}' -f $last } else { 'Aucune sauvegarde réussie' }
    if ($s.LastBackupResultHR -ne 0) { $detail += (' · dernière tentative en échec (code 0x{0:X8})' -f $s.LastBackupResultHR) }
    if ($s.NextBackupTime -and $s.NextBackupTime.Year -gt 2000) { $detail += (' · prochaine le {0:dd/MM/yyyy HH:mm}' -f $s.NextBackupTime) }
    & $add 'Sauvegarde Windows Server' $state $detail $(if ($state -ne 'ok') { 'VssRestart' }) '' 'voir le détail dans wbadmin.msc (disque de destination plein ou débranché, enregistreur VSS en échec) puis relancer une sauvegarde'
    1
}

# Veeam (Agent ou Backup & Replication) : dernière tâche terminée (événement 190) et son résultat. Renvoie 1 si présent.
function Add-ServerVeeamRows($add) {
    $svc = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^Veeam' })
    if (-not $svc.Count) { return 0 }
    $ev = @(@(foreach ($log in 'Veeam Agent', 'Veeam Backup') { Get-DiagEvents $log -Id 190 -Days 7 }) | Sort-Object TimeCreated -Descending)
    if (-not $ev.Count) { & $add 'Sauvegarde Veeam' 'err' 'Aucune tâche Veeam terminée depuis 7 jours' '' '' 'ouvrir la console Veeam : tâche désactivée, cible injoignable ou licence expirée'; return 1 }
    # Plusieurs tâches : on juge toutes celles des dernières 24 h (une tâche en échec n'est pas masquée par la réussite d'une autre).
    $recent = @($ev | Where-Object { $_.TimeCreated -gt $ev[0].TimeCreated.AddHours(-24) })
    $failed = @($recent | Where-Object { "$($_.Message)" -match '(?i)failed|échec|error' })
    $warned = @($recent | Where-Object { "$($_.Message)" -match '(?i)warning|avertissement' })
    $shown = if ($failed.Count) { $failed[0] } elseif ($warned.Count) { $warned[0] } else { $ev[0] }
    $state = if ($failed.Count) { 'err' } elseif ($warned.Count) { 'warn' } else { 'ok' }
    # Tâche quotidienne qui ne tourne plus : dernière réussite ancienne (comme la Sauvegarde Windows Server).
    $age = ((Get-Date) - $ev[0].TimeCreated).TotalDays
    if ($age -gt 3) { $state = 'err' } elseif ($age -gt 2 -and $state -eq 'ok') { $state = 'warn' }
    $msg = "$(if ($age -gt 2) { 'aucune tâche depuis {0:N0} jours · ' -f $age })$($shown.Message)"
    & $add 'Sauvegarde Veeam' $state ('{0} tâche(s) en 24 h ; {1} le {2:dd/MM/yyyy HH:mm} : {3}' -f $recent.Count, $(if ($state -eq 'ok') { 'dernière' } else { 'en défaut' }), $shown.TimeCreated, ($msg -split '\r?\n')[0]) '' '' 'ouvrir la console Veeam et lire le détail de la tâche (espace sur la cible, enregistreur VSS, mot de passe du compte)'
    1
}

# Enregistreurs VSS (vssadmin, administrateur) : un enregistreur en échec fait échouer les sauvegardes.
function Add-ServerVssRows($add) {
    $writers = @(ConvertFrom-VssWriters @(& vssadmin.exe list writers 2>$null))
    if (-not $writers.Count) { & $add 'Enregistreurs VSS' 'warn' 'Liste illisible (administrateur nécessaire)' '' '' 'relancer l''analyse en administrateur'; return }
    $bad = @($writers | Where-Object { $_.Failed })
    if (-not $bad.Count) { & $add 'Enregistreurs VSS' 'ok' "$($writers.Count) enregistreur(s), tous stables"; return }
    foreach ($w in $bad) {
        $svc = Get-VssWriterService $w.Name
        & $add "Enregistreur VSS « $($w.Name) »" 'err' "État [$($w.State)], dernière erreur : $($w.Error) : les sauvegardes qui l'utilisent échouent" $(if ($svc) { 'VssWriterReset' } else { 'VssRestart' }) $svc 'redémarrer le service qui le porte (ou le serveur, hors heures de travail), puis relancer la sauvegarde'
    }
}

# Volumes : place libre de chaque volume fixe.
function Add-ServerVolumeRows($add) {
    foreach ($v in @(Get-CimInstance Win32_Volume -Filter 'DriveType = 3' -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.Capacity -gt 1GB })) {
        $pct = 100 * $v.FreeSpace / $v.Capacity
        $st = if ($pct -lt 10) { 'err' } elseif ($pct -lt 15) { 'warn' } else { 'ok' }
        $fix = if ($st -ne 'ok' -and $v.DriveLetter -eq $env:SystemDrive) { 'DiskClean' }
        & $add "Volume $($v.DriveLetter)" $st ('{0:N0} Go libres sur {1:N0} Go ({2:N0} %)' -f ($v.FreeSpace / 1GB), ($v.Capacity / 1GB), $pct) $fix '' 'libérer de la place (anciens journaux IIS, sauvegardes locales, profils supprimés) ou agrandir le volume'
    }
}

# Disques physiques, espaces de stockage, contrôleurs RAID (journal Système), quotas FSRM.
function Add-ServerDiskRows($add) {
    $pd = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { "$($_.HealthStatus)" -notin 'Healthy', '0' })
    if ($pd.Count) { & $add 'Disques physiques' 'err' "État dégradé : $(($pd | ForEach-Object { "$($_.FriendlyName) ($($_.HealthStatus))" }) -join ', ')" '' '' 'remplacer le disque signalé au plus vite et vérifier que la sauvegarde est récente' }
    $vd = @(Get-VirtualDisk -ErrorAction SilentlyContinue | Where-Object { "$($_.OperationalStatus)" -notin 'OK', '2' })
    if ($vd.Count) { & $add 'Espaces de stockage' 'err' "Disques virtuels dégradés : $(($vd | ForEach-Object { "$($_.FriendlyName) ($($_.OperationalStatus))" }) -join ', ')" '' '' 'Gestionnaire de serveur › Pools de stockage : remplacer le disque en défaut puis réparer le disque virtuel' }
    $raidRx = '(?i)megaraid|megasas|percsas|lsi_sas|hpcisss|smartpqi|arcsas|iastor|hpsa|aacraid'
    $raid = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2, 3; StartTime = (Get-Date).AddDays(-7) } -MaxEvents 30000 -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match $raidRx })
    if ($raid.Count) { & $add 'Contrôleur RAID' 'err' "$($raid.Count) alerte(s) du contrôleur en 7 jours ($($raid[0].ProviderName)) : $(("$($raid[0].Message)" -split '\r?\n')[0])" '' '' 'ouvrir l''outil du constructeur (Dell OpenManage, HPE iLO / SSA, LSI Storage Authority) : disque à remplacer ou reconstruction en cours' }
    if (-not $pd.Count -and -not $vd.Count -and -not $raid.Count) { & $add 'Disques et RAID' 'ok' 'Aucun disque dégradé ni alerte de contrôleur en 7 jours' }
    if (Get-Command Get-FsrmQuota -ErrorAction SilentlyContinue) {
        $q = @(Get-FsrmQuota -ErrorAction SilentlyContinue | Where-Object { $_.Size -gt 0 -and $_.Usage / $_.Size -ge 0.85 })
        if ($q.Count) { & $add 'Quotas de dossiers' 'warn' "Presque pleins : $(($q | ForEach-Object { '{0} ({1:N0} %)' -f $_.Path, (100 * $_.Usage / $_.Size) }) -join ', ')" '' '' 'agrandir le quota (Gestionnaire de ressources du serveur de fichiers) ou faire trier les fichiers par le client' }
        else { & $add 'Quotas de dossiers' 'ok' 'Aucun quota presque plein' }
    }
}
#endregion
