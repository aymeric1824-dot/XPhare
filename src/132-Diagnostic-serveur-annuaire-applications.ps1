#region Diagnostic du serveur : annuaire Active Directory, applications (SQL Server, WSUS, DFS), certificats, durcissement
# Seuils communs aux analyses et aux corrections (qui revérifient avant d'agir).
function Get-ServerRetention { @{ AdInactiveDays = 365; IisLogDays = 90; CertWarnDays = 30 } }

# --- Lecteurs testables (entrées simples, sans accès au système) ---

# Comptes inactifs : activés, créés et sans connexion depuis plus de $Days jours. Jamais l'Administrateur intégré
# (RID 500), un compte de service (SPN) ni un compte d'ordinateur ou d'approbation (nom en $).
function Select-InactiveAdAccounts($Accounts, [datetime]$Now, [int]$Days) {
    $limit = $Now.AddDays(-$Days)
    @($Accounts | Where-Object { $_.Enabled -and $_.Rid -ne 500 -and -not $_.HasSpn -and -not $_.Privileged -and $_.Name -notlike '*$' -and $_.Created -lt $limit -and $_.LastLogon -lt $limit } | Sort-Object LastLogon)
}

# Tests en échec dans la sortie de « dcdiag /q » (anglais ou français).
function ConvertFrom-DcdiagOutput([string[]]$Lines) {
    @($Lines | ForEach-Object { if ($_ -match '(?i)(?:failed test|a échoué au test|échec du test)\s+(\S+)') { $Matches[1] } } | Sort-Object -Unique)
}

# Certificats qui expirent bientôt (ou ont expiré il y a moins de 90 jours) : avec clé privée, pas auto-signés, et
# sans certificat plus récent du même sujet (déjà renouvelé : l'ancien est un simple reste).
function Select-ExpiringCertificates($Certs, [datetime]$Now, [int]$Days) {
    # Renouvelé = même sujet, ou mêmes noms DNS quand le sujet est vide (certificats de contrôleur de domaine, LDAPS) ;
    # sans sujet ni nom, aucun rapprochement : le certificat reste signalé.
    $key = { param($x) if ("$($x.Subject)") { "S:$($x.Subject)" } elseif (@($x.DnsNameList).Count) { 'D:' + ((@($x.DnsNameList) | ForEach-Object { "$_" } | Sort-Object) -join ',') } else { '' } }
    $usable = @($Certs | Where-Object { $_.HasPrivateKey -and $_.Subject -ne $_.Issuer })
    @($usable | Where-Object {
        $c = $_; $ck = & $key $c
        $c.NotAfter -lt $Now.AddDays($Days) -and $c.NotAfter -gt $Now.AddDays(-90) -and
            -not ($ck -and @($usable | Where-Object { (& $key $_) -eq $ck -and $_.NotAfter -ge $Now.AddDays($Days) }).Count)
    } | Sort-Object NotAfter)
}

# Dossier des journaux IIS (applicationHost.config, valeur par défaut des sites), variables d'environnement développées.
function Get-IisLogDirectory([string]$ConfigText) {
    $dir = '%SystemDrive%\inetpub\logs\LogFiles'
    if ($ConfigText) {
        try { $d = ([xml]$ConfigText).configuration.'system.applicationHost'.sites.siteDefaults.logFile.directory; if ($d) { $dir = "$d" } } catch { }
    }
    [Environment]::ExpandEnvironmentVariables($dir)
}

# Bases SQL à signaler : hors ligne, sans sauvegarde complète depuis 7 jours, journal de transactions qui grossit
# (mode complet sans sauvegarde du journal depuis 24 h, plus gros que la base et que 1 Go).
function Get-SqlDatabaseIssues($Databases, [datetime]$Now) {
    @(foreach ($d in $Databases) {
        if ($d.State -ne 'ONLINE') { [pscustomobject]@{ Kind = 'state'; Name = $d.Name; Text = "$($d.Name) ($($d.State))" }; continue }
        if ($d.Name -ne 'model' -and (-not $d.LastFull -or $d.LastFull -lt $Now.AddDays(-7))) {
            [pscustomobject]@{ Kind = 'backup'; Name = $d.Name; Text = "$($d.Name) ($(if ($d.LastFull) { 'dernière le {0:dd/MM/yyyy}' -f $d.LastFull } else { 'jamais sauvegardée' }))" }
        }
        if ($d.Recovery -eq 'FULL' -and (-not $d.LastLog -or $d.LastLog -lt $Now.AddDays(-1)) -and $d.LogMb -gt [math]::Max(1024, $d.DataMb)) {
            [pscustomobject]@{ Kind = 'log'; Name = $d.Name; Text = '{0} (journal {1:N1} Go pour {2:N1} Go de données)' -f $d.Name, ($d.LogMb / 1024), ($d.DataMb / 1024) }
        }
    })
}

# --- Annuaire Active Directory (contrôleur de domaine) ---

# Comptes utilisateurs de l'annuaire : nom, activé, dernière connexion (répliquée, à 14 jours près), création, RID,
# compte de service (SPN), mot de passe qui n'expire jamais.
function Get-AdUserAccounts {
    $s = [adsisearcher]'(&(objectCategory=person)(objectClass=user))'
    $s.PageSize = 1000
    foreach ($p in 'samaccountname', 'useraccountcontrol', 'lastlogontimestamp', 'whencreated', 'objectsid', 'serviceprincipalname', 'admincount') { [void]$s.PropertiesToLoad.Add($p) }
    $res = $s.FindAll()
    try {
        @(foreach ($r in $res) {
            $p = $r.Properties
            $uac = [int]"$($p['useraccountcontrol'][0])"
            $ll = if ($p['lastlogontimestamp'].Count) { [datetime]::FromFileTime([int64]"$($p['lastlogontimestamp'][0])") } else { [datetime]::MinValue }
            $sid = (New-Object Security.Principal.SecurityIdentifier ([byte[]]$p['objectsid'][0]), 0).Value
            [pscustomobject]@{ Name = "$($p['samaccountname'][0])"; Enabled = -not ($uac -band 2); PwdNeverExpires = [bool]($uac -band 0x10000)
                               LastLogon = $ll; Created = [datetime]$p['whencreated'][0]; Rid = [int]($sid -split '-')[-1]; HasSpn = $p['serviceprincipalname'].Count -gt 0
                               Privileged = "$($p['admincount'][0])" -eq '1' }
        })
    }
    finally { $res.Dispose() }
}

# Rôles FSMO : détenteur de chacun joignable (port LDAP), jamais un contrôleur supprimé.
function Add-ServerFsmoRows($add, [string]$Dn, [string]$ConfigDn, [string]$SchemaDn) {
    $roles = [ordered]@{ 'Émulateur PDC' = $Dn; 'Maître RID' = "CN=RID Manager`$,CN=System,$Dn"; 'Maître d''infrastructure' = "CN=Infrastructure,$Dn"
                         'Maître d''attribution de noms' = "CN=Partitions,$ConfigDn"; 'Contrôleur de schéma' = $SchemaDn }
    $bad = @(); $reach = @{}
    foreach ($k in $roles.Keys) {
        $owner = "$(([ADSI]"LDAP://$($roles[$k])").fSMORoleOwner)"
        if (-not $owner -or $owner -match '\\0ADEL:|CNF:') { $bad += "$k : détenu par un contrôleur supprimé"; continue }
        $hostName = "$(([ADSI]"LDAP://$($owner -replace '^CN=NTDS Settings,', '')").dNSHostName)"
        if (-not $hostName) { $bad += "$k : contrôleur introuvable"; continue }
        if (-not $reach.ContainsKey($hostName)) { $reach[$hostName] = Test-TcpPort $hostName 389 }
        if (-not $reach[$hostName]) { $bad += "$k : $hostName injoignable" }
    }
    if ($bad.Count) { & $add 'Rôles FSMO' 'err' ($bad -join ' · ') '' '' 'remettre en route le contrôleur qui détient le rôle ; s''il a disparu pour de bon, saisir le rôle sur un contrôleur sain (ntdsutil › roles › seize), avec le niveau 2' }
    else { & $add 'Rôles FSMO' 'ok' "Détenteurs joignables : $(@($reach.Keys) -join ', ')" }
}

# Comptes : inactifs depuis plus d'un an (désactivables), mots de passe qui n'expirent jamais.
function Add-ServerAdUserRows($add) {
    try { $acc = @(Get-AdUserAccounts) }
    catch { & $add 'Comptes du domaine' 'warn' "Lecture impossible : $($_.Exception.Message)" '' '' 'relancer l''analyse avec un compte administrateur du domaine'; return }
    $days = (Get-ServerRetention).AdInactiveDays
    $inactive = @(Select-InactiveAdAccounts $acc (Get-Date) $days)
    # Comptes d'administration (adminCount = 1 : Admins du domaine, opérateurs…) jamais désactivés en lot : signalés à part.
    $admins = @(Select-InactiveAdAccounts @($acc | Where-Object { $_.Privileged } | ForEach-Object { $c = $_.PSObject.Copy(); $c.Privileged = $false; $c }) (Get-Date) $days)
    $batch = 50   # par passage : question lisible, ligne de commande administrateur sous sa limite
    if ($inactive.Count) {
        $shown = ($inactive | Select-Object -First 10 | ForEach-Object { '{0} ({1})' -f $_.Name, $(if ($_.LastLogon.Year -gt 1601) { 'dernière connexion {0:MM/yyyy}' -f $_.LastLogon } else { 'jamais connecté' }) }) -join ', '
        & $add 'Comptes inactifs depuis plus d''un an' 'warn' "$($inactive.Count) compte(s) encore actif(s) sans connexion depuis plus de $days jours : $shown$(if ($inactive.Count -gt 10) { '…' })$(if ($inactive.Count -gt $batch) { " · désactivation par lots de $batch (relancer l'analyse pour la suite)" })$(if ($admins.Count) { " · $($admins.Count) compte(s) d'administration inactif(s), à voir à la main : $(($admins | Select-Object -First 5 | ForEach-Object { $_.Name }) -join ', ')" })" 'AdDisableInactive' (($inactive | Select-Object -First $batch | ForEach-Object { $_.Name }) -join ', ') 'désactiver ces comptes après accord du client (ils restent réactivables), puis les supprimer plus tard s''ils ne servent plus'
    }
    else { & $add 'Comptes inactifs depuis plus d''un an' 'ok' "Aucun parmi $(@($acc | Where-Object { $_.Enabled }).Count) compte(s) actif(s)" }
    $never = @($acc | Where-Object { $_.Enabled -and $_.PwdNeverExpires -and -not $_.HasSpn -and $_.Rid -ne 500 -and $_.Name -notlike '*$' })
    if ($never.Count) { & $add 'Mots de passe sans expiration' 'warn' "$($never.Count) compte(s) : $(($never | Select-Object -First 8 | ForEach-Object { $_.Name }) -join ', ')$(if ($never.Count -gt 8) { '…' })" '' '' 'Utilisateurs et ordinateurs Active Directory › compte › Compte : décocher « Le mot de passe n''expire jamais » (sauf comptes de service, à passer en comptes de service gérés)' }
    else { & $add 'Mots de passe sans expiration' 'ok' 'Aucun compte de personne' }
}

function Get-DiagServerAd {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Arg, $Solution) Add-ServerRow $rows $Label $State $Detail $Fix $Arg $Solution }
    if (-not (Get-Service NTDS -ErrorAction SilentlyContinue)) { & $add 'Annuaire Active Directory' 'ok' 'Ce serveur n''est pas contrôleur de domaine : rien à analyser ici'; return , $rows.ToArray() }
    if (Get-Command dcdiag.exe -ErrorAction SilentlyContinue) {
        $out = @(& dcdiag.exe /q 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
        $failed = @(ConvertFrom-DcdiagOutput $out)
        if ($failed.Count) { & $add 'Tests du contrôleur (dcdiag)' 'err' "En échec : $($failed -join ', ')" '' '' 'lancer « dcdiag /v » en administrateur pour le détail de chaque test, puis corriger dans l''ordre : DNS, heure, réplication, SYSVOL' }
        elseif ($out.Count) { & $add 'Tests du contrôleur (dcdiag)' 'warn' "Résultat inattendu : $($out[0])" '' '' 'relancer l''analyse en administrateur du domaine ; sinon lancer « dcdiag /v » et lire le détail' }
        else { & $add 'Tests du contrôleur (dcdiag)' 'ok' 'Tous les tests réussis' }
    }
    try {
        $root = [ADSI]'LDAP://RootDSE'
        Add-ServerFsmoRows $add "$($root.defaultNamingContext)" "$($root.configurationNamingContext)" "$($root.schemaNamingContext)"
    }
    catch { & $add 'Rôles FSMO' 'warn' "Lecture impossible : $($_.Exception.Message)" '' '' 'lancer « netdom query fsmo » en administrateur' }
    $gp = @(Get-DiagEvents 'System' -Provider 'Microsoft-Windows-GroupPolicy' -Level 1, 2 -Days 7)
    # Erreurs suivies d'une application réussie (1500 à 1503) : problème déjà réglé, plus signalé.
    $gpFixed = $false
    $gpOk = @(Get-DiagEvents 'System' -Provider 'Microsoft-Windows-GroupPolicy' -Id 1500, 1501, 1502, 1503 -Days 7 | Sort-Object TimeCreated -Descending)
    if ($gp.Count -and $gpOk.Count -and $gpOk[0].TimeCreated -gt ($gp | Sort-Object TimeCreated -Descending)[0].TimeCreated) { $gp = @() ; $gpFixed = $true }
    if ($gp.Count) { & $add 'Stratégies de groupe' 'warn' "$($gp.Count) erreur(s) d'application en 7 jours (dernière : événement $($gp[0].Id), $(("$($gp[0].Message)" -split '\r?\n')[0]))" '' '' '1058 / 1030 : SYSVOL inaccessible (réplication DFSR, DNS) ; lancer « gpresult /h » et la Gestion des stratégies de groupe (gpmc.msc) › Résultats' }
    else { & $add 'Stratégies de groupe' 'ok' $(if ($gpFixed) { 'Erreurs passées, stratégies appliquées depuis sans erreur' } else { 'Aucune erreur d''application en 7 jours' }) }
    Add-ServerAdUserRows $add
    , $rows.ToArray()
}

# --- Applications du serveur : SQL Server, WSUS, réplication DFS ---

# Instances SQL Server installées (registre) : nom, service Windows, nom de connexion.
function Get-SqlInstances {
    $k = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL' -ErrorAction SilentlyContinue
    if (-not $k) { return @() }
    @($k.PSObject.Properties | Where-Object { $_.Name -notin 'PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider' } | ForEach-Object {
        $default = $_.Name -eq 'MSSQLSERVER'
        [pscustomobject]@{ Name = $_.Name; Service = $(if ($default) { 'MSSQLSERVER' } else { "MSSQL`$$($_.Name)" }); Server = $(if ($default) { '.' } else { ".\$($_.Name)" }) }
    })
}

# Bases d'une instance (lecture seule, compte Windows actuel) : état, mode de récupération, dernières sauvegardes, tailles.
function Read-SqlDatabases([string]$Server) {
    $cn = New-Object Data.SqlClient.SqlConnection "Server=$Server;Database=master;Integrated Security=SSPI;Connect Timeout=5;Application Name=XPhare"
    try {
        $cn.Open()
        $cmd = $cn.CreateCommand()
        $cmd.CommandTimeout = 30
        $cmd.CommandText = @'
SELECT d.name, d.state_desc, d.recovery_model_desc,
  (SELECT MAX(b.backup_finish_date) FROM msdb.dbo.backupset b WHERE b.database_name = d.name AND b.type IN ('D', 'I')) AS last_full,
  (SELECT MAX(b.backup_finish_date) FROM msdb.dbo.backupset b WHERE b.database_name = d.name AND b.type = 'L') AS last_log,
  (SELECT SUM(CAST(f.size AS bigint)) * 8 / 1024 FROM sys.master_files f WHERE f.database_id = d.database_id AND f.type = 1) AS log_mb,
  (SELECT SUM(CAST(f.size AS bigint)) * 8 / 1024 FROM sys.master_files f WHERE f.database_id = d.database_id AND f.type = 0) AS data_mb
FROM sys.databases d WHERE d.name <> 'tempdb'
'@
        $rd = $cmd.ExecuteReader()
        $val = { param($v) if ($v -is [DBNull]) { $null } else { $v } }
        $out = @(while ($rd.Read()) {
            [pscustomobject]@{ Name = "$($rd['name'])"; State = "$($rd['state_desc'])"; Recovery = "$($rd['recovery_model_desc'])"
                               LastFull = & $val $rd['last_full']; LastLog = & $val $rd['last_log']; LogMb = [double]"0$(& $val $rd['log_mb'])"; DataMb = [double]"0$(& $val $rd['data_mb'])" }
        })
        $rd.Close()
        $out
    }
    finally { $cn.Dispose() }
}

# SQL Server : service de chaque instance, bases hors ligne, sauvegardes, journaux de transactions. Renvoie 1 si présent.
function Add-ServerSqlRows($add) {
    $inst = @(Get-SqlInstances)
    if (-not $inst.Count) { return 0 }
    foreach ($i in $inst) {
        $label = "SQL Server ($($i.Name))"
        $svc = Get-CimInstance Win32_Service -Filter "Name = '$($i.Service -replace "'", "''")'" -ErrorAction SilentlyContinue
        if (-not $svc) { & $add $label 'warn' "Service $($i.Service) introuvable" '' '' 'réparer l''instance SQL Server depuis Programmes et fonctionnalités'; continue }
        if ($svc.State -ne 'Running') {
            if ($svc.StartMode -eq 'Auto') { & $add $label 'err' 'Service arrêté (démarrage automatique) : les logiciels qui utilisent cette base ne fonctionnent plus' 'ServiceRestart' $i.Service 'démarrer le service ; s''il s''arrête, lire le journal ERRORLOG de l''instance (disque plein, mot de passe du compte de service)' }
            else { & $add $label 'ok' 'Service arrêté (démarrage manuel)' }
            continue
        }
        try { $dbs = @(Read-SqlDatabases $i.Server) }
        # La nuit, le compte système n'est en général pas administrateur SQL : pas d'alerte chaque nuit pour cela.
        catch { if ($ServerWatchRun) { & $add $label 'ok' 'Bases non lues par le compte système la nuit (droits SQL) : contrôlées par l''analyse lancée en journée' ; continue }  # controle-ok : définie seulement par la surveillance de nuit
                & $add $label 'warn' "Bases non lues : $($_.Exception.Message)" '' '' 'relancer l''analyse avec un compte administrateur de l''instance (sysadmin), ou contrôler les sauvegardes dans SQL Server Management Studio'; continue }
        $issues = @(Get-SqlDatabaseIssues $dbs (Get-Date))
        $state = @($issues | Where-Object Kind -eq 'state'); $backup = @($issues | Where-Object Kind -eq 'backup'); $log = @($issues | Where-Object Kind -eq 'log')
        if ($state.Count) { & $add "$label · bases" 'err' "Hors ligne ou en défaut : $(($state | ForEach-Object Text) -join ', ')" '' '' 'SQL Server Management Studio : état de la base (RECOVERY_PENDING : disque plein ou fichier manquant ; SUSPECT : niveau 2, ne rien supprimer)' }
        if ($backup.Count) { & $add "$label · sauvegardes" 'err' "Sans sauvegarde complète depuis 7 jours : $(($backup | ForEach-Object Text) -join ', ')" '' '' 'vérifier que la sauvegarde du serveur sauvegarde aussi SQL (Veeam avec traitement des applications, ou plan de maintenance SQL), puis lancer une sauvegarde' }
        if ($log.Count) { & $add "$label · journaux de transactions" 'warn' "Journal qui grossit sans sauvegarde : $(($log | ForEach-Object Text) -join ', ')" '' '' 'planifier une sauvegarde du journal (mode de récupération complet), ou passer la base en mode simple si le client n''a pas besoin de restauration à la minute ; ne jamais supprimer le fichier .ldf' }
        if (-not $issues.Count) { & $add $label 'ok' "$($dbs.Count) base(s) en ligne, sauvegardées depuis moins de 7 jours" }
    }
    1
}

# WSUS : dernière synchronisation avec Microsoft, postes qui ne remontent plus depuis 30 jours. Renvoie 1 si présent.
function Add-ServerWsusRows($add) {
    if (-not (Get-Service WsusService -ErrorAction SilentlyContinue)) { return 0 }
    try {
        Import-Module UpdateServices -ErrorAction Stop
        $w = Get-WsusServer -ErrorAction Stop
        $sync = $w.GetSubscription().GetLastSynchronizationInfo()
        $all = $w.GetComputerTargetCount((New-Object Microsoft.UpdateServices.Administration.ComputerTargetScope))
        $scope = New-Object Microsoft.UpdateServices.Administration.ComputerTargetScope
        $scope.ToLastReportedStatusTime = (Get-Date).AddDays(-30)
        $late = $w.GetComputerTargetCount($scope)
    }
    catch { & $add 'WSUS' 'warn' "Lecture impossible : $($_.Exception.Message)" '' '' 'relancer l''analyse en administrateur, ou ouvrir la console WSUS'; return 1 }
    if (-not $sync -or -not $sync.StartTime -or $sync.StartTime.Year -lt 2000) { & $add 'Synchronisation WSUS' 'err' 'Jamais synchronisé avec Microsoft' '' '' 'console WSUS › Synchronisations › Synchroniser maintenant ; vérifier l''accès Internet et le proxy du serveur' }
    else {
        $age = ((Get-Date) - $sync.StartTime).TotalDays
        $st = if ("$($sync.Result)" -ne 'Succeeded' -or $age -gt 7) { 'err' } elseif ($age -gt 2) { 'warn' } else { 'ok' }
        & $add 'Synchronisation WSUS' $st ('Dernière le {0:dd/MM/yyyy HH:mm} : {1}' -f $sync.StartTime, $sync.Result) '' '' 'console WSUS › Synchronisations : lire l''erreur, puis Synchroniser maintenant ; si la base est trop grosse, lancer l''Assistant Nettoyage du serveur'
    }
    & $add 'Postes suivis par WSUS' $(if ($late -gt 0) { 'warn' } else { 'ok' }) "$all poste(s), dont $late sans nouvelles depuis 30 jours" '' '' 'postes éteints, retirés ou qui ne trouvent plus le serveur WSUS (stratégie de groupe) : supprimer les anciens de la console, et lancer « wuauclt /reportnow » ou « usoclient StartScan » sur les autres'
    1
}

# Réplication DFS des dossiers partagés (hors SYSVOL, vu dans l'annuaire) : état de chaque dossier, zone de transit.
function Add-ServerDfsrRows($add) {
    $rf = @(Get-CimInstance -Namespace 'root/MicrosoftDFS' -ClassName DfsrReplicatedFolderInfo -ErrorAction SilentlyContinue | Where-Object { $_.ReplicationGroupName -ne 'Domain System Volume' })
    if (-not $rf.Count) { return 0 }
    $names = @{ 0 = 'non initialisé'; 1 = 'initialisé'; 2 = 'synchronisation initiale'; 3 = 'récupération automatique'; 4 = 'normal'; 5 = 'en erreur' }
    $bad = @($rf | Where-Object { [int]$_.State -ne 4 })
    if ($bad.Count) {
        $txt = ($bad | ForEach-Object { '{0} ({1})' -f $_.ReplicatedFolderName, $names[[int]$_.State] }) -join ', '
        & $add 'Réplication DFS' $(if (@($bad | Where-Object { [int]$_.State -eq 5 }).Count) { 'err' } else { 'warn' }) $txt '' '' 'Gestion DFS (dfsmgmt.msc) › Rapport de diagnostic ; lire les événements DFS Replication (journal Applications et services)'
    }
    else { & $add 'Réplication DFS' 'ok' "$($rf.Count) dossier(s) répliqué(s), état normal" }
    $staging = @(Get-DiagEvents 'DFS Replication' -Id 4202 -Days 7)
    if ($staging.Count) { & $add 'Zone de transit DFS' 'warn' "$($staging.Count) dépassement(s) en 7 jours : réplication ralentie" '' '' 'agrandir le quota de la zone de transit (dfsmgmt.msc › dossier répliqué › Propriétés › Transit), au moins la taille des 32 plus gros fichiers' }
    1
}

function Get-DiagServerApps {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Arg, $Solution) Add-ServerRow $rows $Label $State $Detail $Fix $Arg $Solution }
    $any = [int](Add-ServerSqlRows $add) + [int](Add-ServerWsusRows $add) + [int](Add-ServerDfsrRows $add)
    if (-not $any) { & $add 'Applications du serveur' 'ok' 'Aucune application reconnue (SQL Server, WSUS, réplication DFS)' }
    , $rows.ToArray()
}

# --- Ajouts aux thèmes existants ---

# Sécurité : certificats de la machine (IIS, LDAPS, RDS…) qui expirent.
function Add-ServerCertRows($add) {
    $days = (Get-ServerRetention).CertWarnDays
    $now = Get-Date
    $certs = @(Get-ChildItem 'Cert:\LocalMachine\My', 'Cert:\LocalMachine\WebHosting' -ErrorAction SilentlyContinue)
    $soon = @(Select-ExpiringCertificates $certs $now $days)
    if (-not $soon.Count) { & $add 'Certificats du serveur' 'ok' "$(@($certs | Where-Object { $_.HasPrivateKey }).Count) certificat(s), aucun n'expire dans les $days jours"; return }
    $txt = ($soon | ForEach-Object { '{0} ({1} le {2:dd/MM/yyyy})' -f (($_.Subject -replace '^CN=', '' -split ',')[0]), $(if ($_.NotAfter -lt $now) { 'expiré' } else { 'expire' }), $_.NotAfter }) -join ', '
    & $add 'Certificats du serveur' $(if (@($soon | Where-Object { $_.NotAfter -lt $now }).Count) { 'err' } else { 'warn' }) $txt '' '' 'renouveler le certificat (autorité interne : certlm.msc › Personnel › Toutes les tâches › Renouveler ; sinon chez le fournisseur), puis le choisir dans IIS (liaisons https), le Bureau à distance ou LDAPS'
}

# Sécurité : TLS 1.0 / 1.1 côté serveur, partages ouverts en écriture à tout le monde, exclusions automatiques de Defender.
function Add-ServerHardeningRows($add) {
    # Windows Server 2025 (build 26100) les coupe par défaut ; avant, ils restent acceptés tant qu'ils ne sont pas désactivés.
    $offByDefault = [Environment]::OSVersion.Version.Build -ge 26100
    $old = @(foreach ($v in '1.0', '1.1') {
        $k = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\TLS $v\Server" -ErrorAction SilentlyContinue
        $on = if ($k -and $null -ne $k.Enabled) { $k.Enabled -ne 0 } elseif ($k -and $k.DisabledByDefault -eq 1) { $false } else { -not $offByDefault }
        if ($on) { "TLS $v" }
    })
    if ($old.Count) { & $add 'Anciens protocoles TLS' 'warn' "Encore acceptés : $($old -join ', ') (chiffrement faible)" '' '' 'les désactiver (clés SCHANNEL\Protocols\TLS 1.x\Server, Enabled = 0, ou l''outil IIS Crypto) après avoir vérifié que les logiciels métier et copieurs gèrent TLS 1.2, puis redémarrer' }
    else { & $add 'Anciens protocoles TLS' 'ok' 'TLS 1.0 et 1.1 refusés' }
    if (Get-Command Get-SmbShare -ErrorAction SilentlyContinue) {
        $open = @(foreach ($sh in @(Get-SmbShare -Special $false -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin 'SYSVOL', 'NETLOGON' -and $_.Path })) {
            $share = @(Get-SmbShareAccess -Name $sh.Name -ErrorAction SilentlyContinue | Where-Object { $_.AccessControlType -eq 0 -or "$($_.AccessControlType)" -eq 'Allow' } |
                       Where-Object { "$($_.AccessRight)" -in 'Full', 'Change', '0', '1' -and $_.AccountName -match '(?i)(^|\\)(everyone|tout le monde)$' })
            if (-not $share.Count) { continue }
            $acl = Get-Acl -LiteralPath $sh.Path -ErrorAction SilentlyContinue
            $ntfs = @(if ($acl) { $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq 'S-1-1-0' -and $_.AccessControlType -eq 'Allow' -and "$($_.FileSystemRights)" -match 'FullControl|Modify|Write' } })
            if ($ntfs.Count) { $sh.Name }
        })
        if ($open.Count) { & $add 'Partages ouverts à tous' 'warn' "Modifiables par « Tout le monde » (partage et dossier) : $($open -join ', ') : un poste infecté peut tout chiffrer" '' '' 'remplacer « Tout le monde » par les groupes du client (Utilisateurs du domaine ou un groupe dédié), d''abord sur le dossier (onglet Sécurité), puis sur le partage' }
        else { & $add 'Partages ouverts à tous' 'ok' 'Aucun partage modifiable par « Tout le monde »' }
    }
    $mp = Get-MpPreference -ErrorAction SilentlyContinue
    if ($mp -and $mp.DisableAutoExclusions) { & $add 'Exclusions automatiques de Defender' 'warn' 'Désactivées : fichiers d''Active Directory, DNS, DHCP et Hyper-V analysés en continu (lenteurs, blocages)' '' '' 'les réactiver (Set-MpPreference -DisableAutoExclusions $false), ou retirer le réglage de la stratégie de groupe qui les coupe' }
}

# Stockage : journaux IIS anciens (souvent plusieurs dizaines de Go sur un serveur web jamais nettoyé).
function Add-ServerIisLogRows($add) {
    if (-not (Get-Service W3SVC -ErrorAction SilentlyContinue)) { return }
    $keep = (Get-ServerRetention).IisLogDays
    $dir = Get-IisLogDirectory "$(Get-Content -LiteralPath (Join-Path $env:windir 'System32\inetsrv\config\applicationHost.config') -Raw -ErrorAction SilentlyContinue)"
    if (-not (Test-Path -LiteralPath $dir)) { return }
    $files = @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(W3SVC|FTPSVC|SMTPSVC)\d+$' } | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -File -Filter '*.log' -ErrorAction SilentlyContinue })
    $limit = (Get-Date).AddDays(-$keep)
    $old = @($files | Where-Object { $_.LastWriteTime -lt $limit })
    $all = [double]($files | Measure-Object Length -Sum).Sum
    $oldSize = [double]($old | Measure-Object Length -Sum).Sum
    if ($oldSize -gt 1GB) { & $add 'Journaux IIS' 'warn' ('{0:N1} Go dans {1}, dont {2:N1} Go de plus de {3} jours ({4} fichier(s))' -f ($all / 1GB), $dir, ($oldSize / 1GB), $keep, $old.Count) 'IisLogPurge' '' "supprimer les journaux de plus de $keep jours, puis activer la suppression automatique (tâche planifiée ou réglage de rotation des journaux)" }
    else { & $add 'Journaux IIS' 'ok' ('{0:N1} Go dans {1}' -f ($all / 1GB), $dir) }
}

# --- Corrections (scripts administrateur) ---
# Comptes inactifs désactivés : liste venue de l'analyse (FixArg), chaque compte revérifié (toujours actif, toujours sans
# connexion depuis le seuil, ni Administrateur intégré ni compte de service), noté dans un fichier pour le réactiver.
$AdDisableInactiveScript = $AdminDirScript + "`$days = $((Get-ServerRetention).AdInactiveDays)`r`n" + @'
$limit = (Get-Date).AddDays(-$days)
$log = Join-Path $adm 'Comptes_desactives.txt'
$done = @(); $kept = @()
foreach ($n in @("$FixArg" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    # Caractères interdits dans un nom de compte (et dans un filtre LDAP) : nom refusé.
    if ($n -notmatch '^[^"/\\\[\]:;|=,+*?<>()\x00]+$') { $kept += "$n (nom invalide)"; continue }
    $s = [adsisearcher]"(&(objectCategory=person)(objectClass=user)(sAMAccountName=$n))"
    foreach ($p in 'useraccountcontrol', 'lastlogontimestamp', 'whencreated', 'objectsid', 'serviceprincipalname', 'admincount') { [void]$s.PropertiesToLoad.Add($p) }
    $r = $s.FindOne()
    if (-not $r) { $kept += "$n (introuvable)"; continue }
    $p = $r.Properties
    $uac = [int]"$($p['useraccountcontrol'][0])"
    $sid = (New-Object Security.Principal.SecurityIdentifier ([byte[]]$p['objectsid'][0]), 0).Value
    $ll = if ($p['lastlogontimestamp'].Count) { [datetime]::FromFileTime([int64]"$($p['lastlogontimestamp'][0])") } else { [datetime]::MinValue }
    if ($uac -band 2) { $kept += "$n (déjà désactivé)"; continue }
    if ($sid -match '-500$' -or $p['serviceprincipalname'].Count -or $ll -ge $limit -or [datetime]$p['whencreated'][0] -ge $limit -or "$($p['admincount'][0])" -eq '1') { $kept += "$n (connexion récente ou compte protégé : gardé)"; continue }
    # Un compte refusé (droits, réplication) n'arrête pas les suivants ; valeur relue juste avant l'écriture.
    try {
        $u = $r.GetDirectoryEntry()
        $u.Properties['userAccountControl'].Value = [int]"$($u.Properties['userAccountControl'].Value)" -bor 2
        $u.CommitChanges()
        Add-Content -LiteralPath $log -Value ('{0:s}|{1}|{2}' -f (Get-Date), $n, $r.Path) -Encoding UTF8
        $done += $n
    }
    catch { $kept += "$n (refusé : $($_.Exception.Message))" }
}
if ($kept.Count) { Write-Host "Non désactivés : $($kept -join ', ')" }
if (-not $done.Count) { Write-Host 'Aucun compte à désactiver'; exit 10 }
Write-Host "Désactivés ($($done.Count)) : $($done -join ', ') · liste gardée dans $log (réactivation : Utilisateurs et ordinateurs Active Directory › compte › Activer le compte)"
'@

# Journaux IIS de plus de 90 jours supprimés : dossier relu dans la configuration d'IIS (jamais celui d'un argument),
# seulement les fichiers .log des sous-dossiers des sites (W3SVC…, FTPSVC…, SMTPSVC…).
$IisLogPurgeScript = "`$keep = $((Get-ServerRetention).IisLogDays)`r`nfunction Get-IisLogDirectory {`r`n$((Get-Item function:Get-IisLogDirectory).Definition)`r`n}`r`n" + @'
$dir = Get-IisLogDirectory "$(Get-Content -LiteralPath (Join-Path $env:windir 'System32\inetsrv\config\applicationHost.config') -Raw -ErrorAction SilentlyContinue)"
if (-not (Test-Path -LiteralPath $dir)) { Write-Host "Dossier des journaux IIS introuvable : $dir"; exit 10 }
$limit = (Get-Date).AddDays(-$keep)
$old = @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(W3SVC|FTPSVC|SMTPSVC)\d+$' } |
         ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -File -Filter '*.log' -ErrorAction SilentlyContinue } | Where-Object { $_.LastWriteTime -lt $limit })
if (-not $old.Count) { Write-Host "Aucun journal de plus de $keep jours dans $dir"; exit 10 }
$size = [double]($old | Measure-Object Length -Sum).Sum
$fail = 0
foreach ($f in $old) { try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop } catch { $fail++ } }
Write-Host ('{0} journal(aux) supprimé(s) dans {1}, {2:N1} Go libérés{3}' -f ($old.Count - $fail), $dir, ($size / 1GB), $(if ($fail) { " · $fail en cours d'utilisation, gardé(s)" }))
'@
#endregion
