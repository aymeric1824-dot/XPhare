#region Analyse des coupures Bureau à distance (RDS), intégrée à l'outil
# Le script d'analyse est gardé ici tel quel (il tourne seul, dans sa propre fenêtre PowerShell) : au clic sur le
# bouton, il est écrit dans le dossier temporaire du compte puis lancé.
#   - Sur un poste : mode poste, sans question, fenêtre masquée ; rapport ouvert et copié dans le dossier RDS de l'outil.
#   - Sur un serveur RDS : fenêtre visible, liste des utilisateurs vus sur la période, compte à choisir.
$RdsAnalysisScript = {
<#
    XPhare · Analyse des déconnexions Bureau à distance (RDS) d'un utilisateur

    À lancer EN ADMINISTRATEUR sur le serveur RDS (hôte de session) :
      clic droit sur le fichier › « Exécuter avec PowerShell »
      ou : powershell -ExecutionPolicy Bypass -File XPhare_AnalyseRDS.ps1 -Utilisateur jdupont [-Jours 14] [-Serveurs RDS01,RDS02]

    -Utilisateur : compte à analyser (jdupont, DOMAINE\jdupont ou jdupont@domaine.fr).
                   Sans valeur : liste des utilisateurs vus sur la période, à choisir.
    -Jours       : période analysée (14 jours par défaut, 90 au plus).
    -Serveurs    : hôtes de session (et passerelle) à interroger, séparés par des virgules.
                   Par défaut : ce serveur, plus les hôtes des collections si ce serveur est le Broker.
                   Serveurs distants interrogés par WinRM (Invoke-Command).
    -Depuis      : date d'un changement (« 05/11/2026 09:15 ») : coupures comparées avant et après.
                   Par défaut : date de mise en place de la connexion persistante, si elle est activée.
    -Poste       : analyser ce PC (connexions Bureau à distance vers un serveur) au lieu d'un serveur.
                   Automatique sur un poste de travail (Windows 10/11) lancé sans -Serveurs.
    -SansOuvrir  : ne pas ouvrir le rapport à la fin.

    Lecture seule : rien n'est modifié sur les serveurs.
    Rapport HTML : C:\Temp\XPhare\RDS\Analyse_RDS_<utilisateur>_<date>.html
#>
param(
    [string]$Utilisateur,
    [ValidateRange(1, 90)][int]$Jours = 14,
    [string[]]$Serveurs,
    [string]$Depuis,
    [switch]$Poste,
    [switch]$SansOuvrir
)

$ErrorActionPreference = 'Continue'
$RdsReportDir = 'C:\Temp\XPhare\RDS'
$Sep1 = [string][char]30   # entre deux champs
$Sep2 = [string][char]31   # entre le nom et la valeur

#region Collecte (exécutée sur chaque serveur : en local, ou à distance par Invoke-Command)
# Sortie à plat (objets de valeurs simples, données empaquetées en chaîne) : WinRM ne transmet pas fidèlement
# les tables imbriquées au-delà de deux niveaux.
$Collect = {
    param([int]$Days)
    $s1 = [string][char]30; $s2 = [string][char]31
    $since = (Get-Date).AddDays(-$Days)
    $missing = New-Object System.Collections.ArrayList
    $read = {
        param([string]$Log, $Ids, $Levels, [switch]$Message, [switch]$Optional)
        $f = @{ LogName = $Log; StartTime = $since }
        if ($Ids) { $f.Id = $Ids }
        if ($Levels) { $f.Level = $Levels }
        $ev = @()
        try { $ev = @(Get-WinEvent -FilterHashtable $f -ErrorAction Stop) }
        catch {
            $id = "$($_.FullyQualifiedErrorId)"
            if ($id -notlike 'NoMatchingEventsFound*' -and -not ($Optional -and $id -like 'NoMatchingLogsFound*')) { [void]$missing.Add("$Log : $($_.Exception.Message)") }
        }
        foreach ($e in $ev) {
            $pairs = New-Object System.Collections.ArrayList
            try {
                $x = [xml]$e.ToXml()
                $ud = $x.Event.UserData
                if ($ud -is [Xml.XmlElement] -and $ud.FirstChild) { foreach ($n in $ud.FirstChild.ChildNodes) { if ($n -is [Xml.XmlElement]) { [void]$pairs.Add("$($n.LocalName)$s2$($n.InnerText)") } } }
                $ed = $x.Event.EventData
                if ($ed -is [Xml.XmlElement]) {
                    $i = 0
                    foreach ($n in $ed.ChildNodes) { if ($n -is [Xml.XmlElement]) { $k = $n.GetAttribute('Name'); if (-not $k) { $k = "$i" }; [void]$pairs.Add("$k$s2$($n.InnerText)"); $i++ } }
                }
            } catch {}
            $msg = ''
            if ($Message) { try { $msg = (("$($e.Message)" -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 3) -join ' ') } catch {} }
            [pscustomobject]@{ Kind = 'Event'; Server = $env:COMPUTERNAME; Log = $Log; Id = [int]$e.Id; Time = $e.TimeCreated; Level = [int]$e.Level
                               Provider = "$($e.ProviderName)"; Data = ($pairs -join $s1); Message = $msg }
        }
    }
    & $read 'Microsoft-Windows-TerminalServices-LocalSessionManager/Operational' @(21, 23, 24, 25, 39, 40)
    & $read 'Microsoft-Windows-RemoteDesktopServices-RdpCoreTS/Operational' $null @(1, 2, 3) -Message -Optional
    & $read 'Microsoft-Windows-TerminalServices-Gateway/Operational' @(302, 303) $null -Message -Optional
    & $read 'System' $null @(1, 2, 3) -Message
    & $read 'System' @(6005, 6006, 6008, 1074) @(4) -Message

    # Réglages des sessions : stratégies (GPO), connexion RDP-Tcp, serveur.
    $set = New-Object System.Collections.ArrayList
    $pol = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' -ErrorAction SilentlyContinue
    $ws = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -ErrorAction SilentlyContinue
    $ts = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue
    $names = 'MaxIdleTime', 'MaxConnectionTime', 'MaxDisconnectionTime', 'fResetBroken', 'KeepAliveEnable', 'KeepAliveInterval', 'SelectTransport', 'fDisableAutoReconnect', 'fSingleSessionPerUser'
    foreach ($n in $names) { if ($pol -and $null -ne $pol.$n) { [void]$set.Add("Pol.$n$s2$($pol.$n)") } }
    foreach ($n in @($names) + @('fInheritMaxIdleTime', 'fInheritMaxSessionTime', 'fInheritMaxDisconnectionTime', 'fInheritResetBroken', 'KeepAliveTimeout')) { if ($ws -and $null -ne $ws.$n) { [void]$set.Add("Rdp.$n$s2$($ws.$n)") } }
    if ($ts -and $null -ne $ts.fSingleSessionPerUser) { [void]$set.Add("Srv.fSingleSessionPerUser$s2$($ts.fSingleSessionPerUser)") }
    # Date de dernière modification de la clé des stratégies : date d'un réglage posé (connexion persistante…),
    # pour comparer les coupures avant et après. PowerShell ne l'expose pas : lue par l'API du registre.
    try {
        if (-not ('XPhareRegTime' -as [type])) {
            Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class XPhareRegTime {
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern int RegOpenKeyEx(UIntPtr hKey, string sub, int opt, int sam, out IntPtr res);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern int RegQueryInfoKey(IntPtr h, IntPtr c, IntPtr cl, IntPtr r, IntPtr sk, IntPtr msk, IntPtr mcl, IntPtr v, IntPtr mvn, IntPtr mvl, IntPtr sd, out long ft);
    [DllImport("advapi32.dll")] static extern int RegCloseKey(IntPtr h);
    public static DateTime Get(string sub) {
        IntPtr h;
        if (RegOpenKeyEx(new UIntPtr(0x80000002u), sub, 0, 0x20119, out h) != 0) return DateTime.MinValue;
        try { long ft; if (RegQueryInfoKey(h, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, out ft) != 0) return DateTime.MinValue; return DateTime.FromFileTime(ft); }
        finally { RegCloseKey(h); }
    }
}
'@
        }
        $kt = [XPhareRegTime]::Get('SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services')
        if ($kt -gt [datetime]::MinValue) { [void]$set.Add("Pol.KeyTime$s2$($kt.ToString('o'))") }
    } catch {}

    # Tâches planifiées (hors Microsoft) : heure de déclenchement, pour les coupures à heure fixe.
    try {
        foreach ($t in Get-ScheduledTask -ErrorAction Stop | Where-Object { "$($_.State)" -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' }) {
            foreach ($tr in @($t.Triggers)) {
                if (-not $tr -or -not $tr.StartBoundary) { continue }
                try { $sb = [datetime]$tr.StartBoundary } catch { continue }
                [pscustomobject]@{ Kind = 'Task'; Server = $env:COMPUTERNAME; Name = "$($t.TaskPath)$($t.TaskName)"; Minute = $sb.Hour * 60 + $sb.Minute
                                   Repeat = "$($tr.Repetition.Interval)"; Author = "$($t.Author)" }
            }
        }
    } catch { [void]$missing.Add("Tâches planifiées : $($_.Exception.Message)") }

    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    [pscustomobject]@{
        Kind = 'Info'; Server = $env:COMPUTERNAME; Since = $since
        Os = "$($os.Caption)"; Boot = $os.LastBootUpTime
        RamGo = $(if ($os) { [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) } else { 0 })
        FreeGo = $(if ($os) { [math]::Round($os.FreePhysicalMemory / 1MB, 1) } else { 0 })
        Settings = ($set -join $s1); Missing = ($missing -join $s1)
    }
}
#endregion

#region Outils
function ConvertFrom-Packed([string]$Text) {
    $h = @{}
    if (-not $Text) { return $h }
    foreach ($p in $Text.Split([char]30)) { $i = $p.IndexOf([char]31); if ($i -gt 0) { $h[$p.Substring(0, $i)] = $p.Substring($i + 1) } }
    $h
}

function ConvertTo-UserKey([string]$Name) {
    if (-not $Name) { return '' }
    $n = $Name.Trim()
    if ($n -match '@') { $n = $n.Split('@')[0] }
    $n.Split('\')[-1].ToLowerInvariant()
}

# « C:\Windows\...\MoUsoCoreWorker.exe (SERVEUR) » (événement 1074) → « MoUsoCoreWorker.exe ».
function Get-ProcessName([string]$Text) { [IO.Path]::GetFileName(($Text -replace '\s*\(.*$', '')) }

function Enc($Text) { [Net.WebUtility]::HtmlEncode("$Text") }

function Format-Duration($Minutes) {
    if ($null -eq $Minutes) { return '?' }
    $m = [int][math]::Round([double]$Minutes)
    if ($m -lt 1) { return "$([int][math]::Round([double]$Minutes * 60)) s" }
    if ($m -lt 60) { return "$m min" }
    '{0} h {1:00}' -f [math]::Floor($m / 60), ($m % 60)
}

function Get-Median($Values) {
    $v = @($Values | Where-Object { $null -ne $_ } | Sort-Object)
    if (-not $v.Count) { return $null }
    if ($v.Count % 2) { return [double]$v[($v.Count - 1) / 2] }
    ([double]$v[$v.Count / 2 - 1] + [double]$v[$v.Count / 2]) / 2
}

# Codes Windows (0x8007xxxx) d'un message traduits en clair.
function Expand-WinCodes([string]$Text) {
    $out = @()
    foreach ($m in [regex]::Matches($Text, '0x8007([0-9A-Fa-f]{4})')) {
        $code = [Convert]::ToInt32($m.Groups[1].Value, 16)
        try { $out += "$($m.Value) : $((New-Object ComponentModel.Win32Exception $code).Message.TrimEnd('.'))" } catch {}
    }
    @($out | Select-Object -Unique)
}

# Valeur de délai (millisecondes) en minutes ; 0 = aucune limite.
function ConvertTo-LimitText($Ms) {
    if ($null -eq $Ms -or "$Ms" -eq '') { return $null }
    $v = [double]$Ms
    if ($v -le 0) { return 'aucune limite' }
    Format-Duration ($v / 60000)
}

# Groupe de dates le plus dense à ±$Window minutes de l'heure de la journée (minuit compris).
function Find-TimeCluster($Times, [int]$Window = 15) {
    $t = @($Times)
    if ($t.Count -lt 3) { return $null }
    $best = $null
    foreach ($a in $t) {
        $ma = $a.Hour * 60 + $a.Minute
        $in = @($t | Where-Object { $d = [math]::Abs(($_.Hour * 60 + $_.Minute) - $ma); [math]::Min($d, 1440 - $d) -le $Window })
        if (-not $best -or $in.Count -gt $best.Count) { $best = $in }
    }
    $days = @($best | ForEach-Object { $_.Date } | Sort-Object -Unique).Count
    $mins = @($best | ForEach-Object { $_.Hour * 60 + $_.Minute })
    $center = [int](Get-Median $mins)
    [pscustomobject]@{ Count = $best.Count; Days = $days; Minute = $center; Text = '{0:00}:{1:00}' -f [math]::Floor($center / 60), ($center % 60) }
}
#endregion

#region Lecture des serveurs
function Get-RdsCollections {
    if (-not (Get-Module -ListAvailable -Name RemoteDesktop)) { return @() }
    try {
        Import-Module RemoteDesktop -ErrorAction Stop
        @(foreach ($c in @(Get-RDSessionCollection -ErrorAction Stop)) {
            # Chaque groupe de réglages se lit avec son commutateur (-Connection : délais ; -Client : redirections ;
            # -UserProfileDisk : profils). Sans nom du Broker, la lecture échoue sur certains serveurs : nouvel essai avec son nom complet.
            $cb = try { [Net.Dns]::GetHostEntry($env:COMPUTERNAME).HostName } catch { $env:COMPUTERNAME }
            $err = $null
            $part = {
                param([string]$Switch)
                foreach ($extra in @(@{}, @{ ConnectionBroker = $cb })) {
                    $extra[$Switch] = $true
                    try { return (Get-RDSessionCollectionConfiguration -CollectionName $c.CollectionName @extra -ErrorAction Stop | Select-Object -First 1) } catch { $script:RdsCfgError = $_.Exception.Message }
                }
            }
            $script:RdsCfgError = $null
            $cfg = & $part 'Connection'
            $cli = & $part 'Client'
            $upd = & $part 'UserProfileDisk'
            if (-not $cfg) { $err = $script:RdsCfgError }
            $redir = @(if ($cli) { @("$($cli.ClientDeviceRedirectionOptions)" -split ',\s*' | Where-Object { $_ -and $_ -ne 'None' }) + @($(if ($cli.ClientPrinterRedirected) { 'Imprimantes' })) } else { @() })
            [pscustomobject]@{
                Error  = $err
                Redirections = $(if ($cli) { if ($redir.Count) { $redir -join ', ' } else { 'aucune' } })
                Monitors = $cli.MaxRedirectedMonitors
                Profile = $(if ($upd) { if ($upd.EnableUserProfileDisk) { "disques de profil dans $($upd.DiskPath) ($($upd.MaxUserProfileDiskSizeGB) Go max)" } else { 'disques de profil désactivés' } })
                Name   = $c.CollectionName
                Idle   = $cfg.IdleSessionLimitMin
                Active = $cfg.ActiveSessionLimitMin
                Disc   = $cfg.DisconnectedSessionLimitMin
                Broken = "$($cfg.BrokenConnectionAction)"
                Hosts  = @(Get-RDSessionHost -CollectionName $c.CollectionName -ErrorAction SilentlyContinue | ForEach-Object SessionHost)
            }
        })
    } catch { Write-Host "  Collections RDS non lues : $($_.Exception.Message)" -ForegroundColor DarkYellow; @() }
}

# Limites de session du compte Active Directory (onglet « Sessions » du compte).
function Get-AdTsLimits([string]$Sam) {
    try {
        $safe = $Sam -replace '([\\*()\x00])', '\$1'
        $s = New-Object DirectoryServices.DirectorySearcher "(&(objectCategory=person)(sAMAccountName=$safe))"
        $r = $s.FindOne()
        if (-not $r) { return $null }
        $u = $r.GetDirectoryEntry()
        $get = { param($n) try { $u.InvokeGet($n) } catch { $null } }
        [pscustomobject]@{ Name = "$($r.Properties['displayname'])"; Idle = & $get 'MaxIdleTime'; Active = & $get 'MaxConnectionTime'; Disc = & $get 'MaxDisconnectionTime'; Broken = & $get 'BrokenConnectionAction' }
    } catch { $null }
}

function Read-Servers([string[]]$Names, [int]$Days) {
    $raw = New-Object System.Collections.ArrayList
    foreach ($s in $Names) {
        $local = $s -in '.', 'localhost', $env:COMPUTERNAME -or $s -like "$env:COMPUTERNAME.*"
        Write-Host "  Lecture des journaux de $s…" -ForegroundColor Gray
        try {
            $out = if ($local) { & $Collect $Days } else { Invoke-Command -ComputerName $s -ScriptBlock $Collect -ArgumentList $Days -ErrorAction Stop }
            foreach ($o in @($out)) { [void]$raw.Add($o) }
        } catch { Write-Host "  $s injoignable par WinRM ($($_.Exception.Message.Split([char]10)[0])) : lancer ce script directement sur ce serveur." -ForegroundColor DarkYellow }
    }
    ConvertTo-ServerData $raw
}

# Regroupe la sortie de la collecte par serveur, données des événements dépaquetées.
function ConvertTo-ServerData($Raw) {
    $servers = [ordered]@{}
    foreach ($o in @($Raw)) {
        if (-not $o) { continue }
        $n = "$($o.Server)"
        if (-not $servers.Contains($n)) { $servers[$n] = [pscustomobject]@{ Name = $n; Info = $null; Events = New-Object System.Collections.ArrayList; Tasks = New-Object System.Collections.ArrayList; Settings = @{}; Missing = @() } }
        $srv = $servers[$n]
        switch ("$($o.Kind)") {
            'Event' { [void]$srv.Events.Add([pscustomobject]@{ Server = $n; Log = "$($o.Log)"; Id = [int]$o.Id; Time = [datetime]$o.Time; Level = [int]$o.Level; Provider = "$($o.Provider)"; Data = (ConvertFrom-Packed "$($o.Data)"); Message = "$($o.Message)" }) }
            'Task'  { [void]$srv.Tasks.Add($o) }
            'Info'  { $srv.Info = $o; $srv.Settings = ConvertFrom-Packed "$($o.Settings)"; $srv.Missing = @("$($o.Missing)".Split([char]30) | Where-Object { $_ }) }
        }
    }
    @($servers.Values)
}

function Get-SeenUsers($Data) {
    $users = @{}
    foreach ($srv in $Data) {
        foreach ($e in $srv.Events) {
            if ($e.Log -notlike '*LocalSessionManager*' -or $e.Id -notin 21, 24, 25) { continue }
            $k = ConvertTo-UserKey $e.Data['User']
            if (-not $k -or $k -match '^(system|système|local service|network service)$') { continue }
            if (-not $users[$k]) { $users[$k] = [pscustomobject]@{ Key = $k; Name = $e.Data['User']; Logons = 0; Disconnects = 0; Last = $e.Time } }
            $u = $users[$k]
            if ($e.Id -eq 24) { $u.Disconnects++ } else { $u.Logons++ }
            if ($e.Time -gt $u.Last) { $u.Last = $e.Time }
        }
    }
    @($users.Values | Sort-Object Disconnects, Logons -Descending)
}
#endregion

#region Analyse
$ReasonCodes = @{
    0  = 'aucune raison donnée par le serveur'
    1  = 'déconnectée par un outil d''administration'
    2  = 'fermée de force par un outil d''administration'
    3  = 'délai d''inactivité atteint'
    4  = 'durée maximale de session atteinte'
    5  = 'même compte connecté depuis un autre poste'
    6  = 'mémoire du serveur épuisée'
    7  = 'connexion refusée par le serveur'
    9  = 'droits insuffisants pour se connecter'
    10 = 'le serveur exige de ressaisir le mot de passe'
    11 = 'déconnexion demandée'
    12 = 'fermeture de session par l''utilisateur'
}

$Categories = [ordered]@{
    Redemarrage = @{ Title = 'Redémarrage du serveur';                  Level = 'err' }
    Admin       = @{ Title = 'Déconnectée par un administrateur ou un script'; Level = 'err' }
    AutrePoste  = @{ Title = 'Même compte ouvert depuis un autre poste'; Level = 'err' }
    Inactivite  = @{ Title = 'Délai d''inactivité du serveur';           Level = 'warn' }
    DureeMax    = @{ Title = 'Durée maximale de session';                Level = 'warn' }
    Memoire     = @{ Title = 'Mémoire du serveur épuisée';               Level = 'err' }
    Refus       = @{ Title = 'Connexion refusée';                        Level = 'err' }
    Reseau      = @{ Title = 'Coupure réseau';                           Level = 'err' }
    Client      = @{ Title = 'Fenêtre fermée ou coupure côté client';    Level = 'warn' }
    Utilisateur = @{ Title = 'Déconnexion ou fermeture par l''utilisateur'; Level = 'ok' }
}

function Get-Owner($Hist, [string]$Sid, [datetime]$At) {
    $list = $Hist[$Sid]
    if (-not $list) { return $null }
    $o = $null
    foreach ($h in $list) { if ($h.Time -le $At.AddSeconds(2)) { $o = $h } else { break } }
    $o
}

function Invoke-RdsAnalysis($Data, [string]$User, [int]$Days, $Collections, $Ad, $Change) {
    $key = ConvertTo-UserKey $User
    $recs = New-Object System.Collections.ArrayList
    $otherCuts = New-Object System.Collections.ArrayList   # coupures des autres utilisateurs (comparaison)
    $activity = @{}                                        # compte › jours de connexion et adresses
    foreach ($srv in $Data) {
        $sn = $srv.Name
        $lsm = @($srv.Events | Where-Object { $_.Log -like '*LocalSessionManager*' } | Sort-Object Time)
        $sys = @($srv.Events | Where-Object { $_.Log -eq 'System' })
        $boots = @($sys | Where-Object { $_.Id -eq 6005 } | Sort-Object Time)
        $shut = @($sys | Where-Object { $_.Id -in 1074, 6006, 6008 } | Sort-Object Time)
        # Propriétaire de chaque session au fil du temps (tous les comptes) : auteur d'une déconnexion (événement 39).
        $hist = @{}
        foreach ($e in $lsm | Where-Object { $_.Id -in 21, 25 }) {
            $sid = "$($e.Data['SessionID'])"
            if (-not $hist[$sid]) { $hist[$sid] = New-Object System.Collections.ArrayList }
            [void]$hist[$sid].Add([pscustomobject]@{ Time = $e.Time; User = $e.Data['User']; Key = (ConvertTo-UserKey $e.Data['User']); Address = $e.Data['Address'] })
        }
        # Journal des sessions + démarrages du serveur, dans l'ordre.
        $timeline = @(@($lsm) + @($boots) | Sort-Object Time)
        $open = @{}     # session ouverte de l'utilisateur : début, adresse
        $disc = @{}     # session déconnectée de l'utilisateur, en attente de reconnexion ou de fermeture
        foreach ($e in $timeline) {
            if ($e.Log -eq 'System') {
                # Démarrage du serveur : les sessions encore ouvertes ou déconnectées ont été perdues.
                $before = @($shut | Where-Object { $_.Time -le $e.Time -and $_.Time -ge $e.Time.AddHours(-2) })
                $stop = $before | Where-Object { $_.Id -eq 1074 } | Select-Object -Last 1
                $end = if ($before.Count) { ($before | Select-Object -Last 1).Time } else { $e.Time }
                $by = if ($stop) { "par $($stop.Data['param7']) ($(Get-ProcessName $stop.Data['param1']))$(if ($stop.Data['param3']) { " · $($stop.Data['param3'])" })" }
                      elseif ($before | Where-Object { $_.Id -eq 6008 }) { 'arrêt brutal (coupure de courant, plantage ou hôte de virtualisation)' } else { 'auteur inconnu' }
                foreach ($sid in @($open.Keys)) {
                    $o = $open[$sid]
                    [void]$recs.Add([pscustomobject]@{ Server = $sn; Session = $sid; Start = $o.Start; End = $end; Address = $o.Address; Type = 'Déconnexion'; Code = $null; By = $null; ByText = "redémarrage $by"
                                                        Reco = $null; LogoffAfter = $null; Category = 'Redemarrage'; Core = @(); Sys = @(); Gw = @() })
                }
                foreach ($sid in @($disc.Keys)) { $disc[$sid].LogoffAfter = 'redémarrage' }
                $open = @{}; $disc = @{}
                continue
            }
            $sid = "$($e.Data['SessionID'])"
            if ((ConvertTo-UserKey $e.Data['User']) -ne $key) { continue }
            switch ($e.Id) {
                { $_ -in 21, 25 } {
                    $r = $disc[$sid]
                    if ($r -and $e.Id -eq 25) {
                        $r.Reco = ($e.Time - $r.End).TotalSeconds; $disc.Remove($sid)
                        $r | Add-Member -NotePropertyName RecoAddress -NotePropertyValue $e.Data['Address'] -Force
                    }
                    $open[$sid] = @{ Start = $e.Time; Address = $e.Data['Address'] }
                }
                24 {
                    $o = $open[$sid]
                    # Fermeture de session : Windows écrit parfois la fermeture (23) avant la déconnexion (24) ; une seule fin.
                    if (-not $o -and @($recs | Where-Object { $_.Server -eq $sn -and $_.Session -eq $sid -and [math]::Abs(($_.End - $e.Time).TotalSeconds) -le 10 }).Count) { break }
                    $r = [pscustomobject]@{ Server = $sn; Session = $sid; Start = $(if ($o) { $o.Start }); End = $e.Time; Address = $(if ($e.Data['Address']) { $e.Data['Address'] } elseif ($o) { $o.Address })
                                            Type = 'Déconnexion'; Code = $null; By = $null; ByText = $null; Reco = $null; LogoffAfter = $null; Category = $null; Core = @(); Sys = @(); Gw = @() }
                    [void]$recs.Add($r); $open.Remove($sid); $disc[$sid] = $r
                }
                23 {
                    $r = $disc[$sid]
                    if ($r) { $r.LogoffAfter = ($e.Time - $r.End).TotalMinutes; $disc.Remove($sid) }
                    elseif ($open[$sid]) {
                        $o = $open[$sid]
                        [void]$recs.Add([pscustomobject]@{ Server = $sn; Session = $sid; Start = $o.Start; End = $e.Time; Address = $o.Address; Type = 'Fermeture'; Code = $null; By = $null; ByText = $null
                                                            Reco = $null; LogoffAfter = $null; Category = $null; Core = @(); Sys = @(); Gw = @() })
                        $open.Remove($sid)
                    }
                }
            }
        }
        # Raison (40) et auteur (39) de chaque fin de session, à ±20 s.
        $e40 = @($lsm | Where-Object Id -eq 40); $e39 = @($lsm | Where-Object Id -eq 39)
        $core = @($srv.Events | Where-Object { $_.Log -like '*RdpCoreTS*' })
        $gw = @($srv.Events | Where-Object { $_.Log -like '*Gateway*' -and $_.Id -eq 303 -and (ConvertTo-UserKey $_.Data['Username']) -eq $key })
        $sysErr = @($sys | Where-Object { $_.Level -in 1, 2, 3 })
        foreach ($r in @($recs | Where-Object { $_.Server -eq $sn -and -not $_.Category })) {
            $near = { param($ev, $sec) @($ev | Where-Object { [math]::Abs(($_.Time - $r.End).TotalSeconds) -le $sec }) }
            $m40 = & $near @($e40 | Where-Object { "$($_.Data['Session'])" -eq $r.Session }) 20 | Select-Object -First 1
            # Entier 64 bits : certains serveurs écrivent des codes hors du tableau publié (3489660929 = 0xD0000001).
            if ($m40) { $v = [long]0; if ([long]::TryParse("$($m40.Data['Reason'])", [ref]$v)) { $r.Code = $v } }
            $m39 = & $near @($e39 | Where-Object { "$($_.Data['TargetSession'])" -eq $r.Session }) 20 | Select-Object -First 1
            if ($m39) {
                $src = "$($m39.Data['Source'])"
                if ($src -and $src -ne $r.Session) {
                    $ow = Get-Owner $hist $src $m39.Time
                    $r.By = if ($ow) { $ow } else { [pscustomobject]@{ Key = ''; User = "session $src"; Address = $null } }
                }
            }
            $r.Core = @(& $near $core 60 | ForEach-Object { $t = "$($_.Message)"; $x = @(Expand-WinCodes $t); if ($t.Length -gt 220) { $t = $t.Substring(0, 220) + '…' }; "RdpCoreTS $($_.Id) : $t$(if ($x.Count) { " ($($x -join ' ; '))" })" } | Select-Object -Unique)
            $r.Sys = @(& $near $sysErr 120 | ForEach-Object { [pscustomobject]@{ Key = "$($_.Provider)/$($_.Id)"; Text = "$($_.Provider) $($_.Id) : $(if ($_.Message.Length -gt 200) { $_.Message.Substring(0, 200) + '…' } else { $_.Message })" } })
            $r.Gw = @(& $near $gw 120 | ForEach-Object { $c = "$($_.Data['ErrorCode'])"; $cm = ''; if ($c -match '^\d{1,9}$' -and [int]$c) { try { $cm = " ($((New-Object ComponentModel.Win32Exception ([int]$c)).Message.TrimEnd('.')))" } catch {} }
                                                         $sec = 0.0; [void][double]::TryParse("$($_.Data['SessionDuration'])", [ref]$sec)
                                                         $len = Format-Duration ($sec / 60)
                                                         "passerelle : session de $len, code $c$cm" })
        }
        # Session fermée juste avant un arrêt du serveur : fermée par le redémarrage, pas par l'utilisateur.
        foreach ($r in @($recs | Where-Object { $_.Server -eq $sn -and $_.Type -eq 'Fermeture' -and -not $_.Category })) {
            $st = @($shut | Where-Object { ($_.Time - $r.End).TotalMinutes -ge -1 -and ($_.Time - $r.End).TotalMinutes -le 10 })
            if (-not $st.Count) { continue }
            $stop = $st | Where-Object { $_.Id -eq 1074 } | Select-Object -First 1
            $r.Category = 'Redemarrage'
            $r.ByText = if ($stop) { "redémarrage par $($stop.Data['param7']) ($(Get-ProcessName $stop.Data['param1']))$(if ($stop.Data['param3']) { " · $($stop.Data['param3'])" })" } else { 'session fermée par l''arrêt du serveur' }
        }

        # Tous les comptes : jours de connexion, adresses, et coupures (déconnexion sans raison connue ni fermeture
        # de session). Sert à savoir si le problème touche aussi les autres, et aux mêmes moments.
        $r40 = @{}; $r23 = @{}
        foreach ($e in $e40) { $s = "$($e.Data['Session'])"; if (-not $r40[$s]) { $r40[$s] = New-Object System.Collections.ArrayList }; [void]$r40[$s].Add($e) }
        foreach ($e in $lsm) {
            if ($e.Id -eq 23) { $s = "$($e.Data['SessionID'])"; if (-not $r23[$s]) { $r23[$s] = New-Object System.Collections.ArrayList }; [void]$r23[$s].Add($e) }
            if ($e.Id -in 21, 25) {
                $k = ConvertTo-UserKey $e.Data['User']; if (-not $k) { continue }
                if (-not $activity[$k]) { $activity[$k] = @{ User = $e.Data['User']; Days = @{}; Nets = @{} } }
                $activity[$k].Days[$e.Time.Date] = 1
                if ("$($e.Data['Address'])" -match '^(\d+\.\d+\.\d+)\.\d+$') { $activity[$k].Nets["$($Matches[1]).x"] = 1 }
            }
        }
        foreach ($e in $lsm) {
            if ($e.Id -ne 24) { continue }
            $k = ConvertTo-UserKey $e.Data['User']
            if (-not $k -or $k -eq $key) { continue }
            $s = "$($e.Data['SessionID'])"
            $m = @($r40[$s] | Where-Object { $_ -and [math]::Abs(($_.Time - $e.Time).TotalSeconds) -le 20 }) | Select-Object -First 1
            $v = [long]-1
            if ($m) { [void][long]::TryParse("$($m.Data['Reason'])", [ref]$v) }
            if ($v -ge 1 -and $v -le 12) { continue }   # raison connue : déconnexion voulue, inactivité, autre poste…
            if (@($r23[$s] | Where-Object { $_ -and [math]::Abs(($_.Time - $e.Time).TotalSeconds) -le 10 }).Count) { continue }   # fermeture de session
            [void]$otherCuts.Add([pscustomobject]@{ Server = $sn; Key = $k; User = $e.Data['User']; Time = $e.Time; Address = $e.Data['Address'] })
        }
    }

    # Classement de chaque fin de session.
    foreach ($r in $recs) {
        if ($r.Category) { continue }
        $code = $r.Code
        $r.Category = if ($r.Type -eq 'Fermeture') { 'Utilisateur' }
            elseif ($r.By -and $r.By.Key -and $r.By.Key -ne $key) { 'Admin' }
            elseif ($r.By -and $r.By.Key -eq $key) { 'AutrePoste' }
            elseif ($r.By) { 'Admin' }
            else {
                switch ($code) {
                    5 { 'AutrePoste' } 3 { 'Inactivite' } 4 { 'DureeMax' } { $_ -in 1, 2 } { 'Admin' } 6 { 'Memoire' } { $_ -in 7, 9, 10 } { 'Refus' }
                    { $_ -in 11, 12 } { 'Utilisateur' }
                    default { if (($null -ne $r.Reco -and $r.Reco -le 300) -or $r.Core.Count) { 'Reseau' } else { 'Client' } }
                }
            }
        $r.ByText = if ($r.ByText) { $r.ByText }
            elseif ($r.By -and $r.Category -eq 'Admin') { "déconnectée par la session de $($r.By.User)" }
            elseif ($r.By -and $r.Category -eq 'AutrePoste') { "reprise par une connexion de $($r.By.User) depuis $(if ($r.By.Address) { $r.By.Address } else { 'un autre poste' })" }
            elseif ($null -ne $code -and $code -ge 0 -and $code -le 12 -and $ReasonCodes.ContainsKey([int]$code)) { "$($ReasonCodes[[int]$code]) (code $code)" }
            elseif ($code -eq 3489660929) { 'code 3489660929 (0xD0000001), non documenté par Microsoft ; souvent signalé avec des coupures réseau ou VPN' }
            elseif ($null -ne $code) { "code $code$(if ($code -gt 65535) { ' (0x{0:X8})' -f $code }), non documenté par Microsoft" }
            else { 'aucune raison enregistrée' }
    }

    $anom = @($recs | Where-Object { $_.Category -ne 'Utilisateur' })
    $findings = New-Object System.Collections.ArrayList
    $addF = { param($Cat, $Level, $Count, $Cause, $Raison, $Solution) [void]$findings.Add([pscustomobject]@{ Category = $Cat; Level = $Level; Count = $Count; Cause = $Cause; Raison = $Raison; Solution = $Solution }) }

    # Réglages lus, chaque source à part.
    $limits = New-Object System.Collections.ArrayList
    foreach ($srv in $Data) {
        $s = $srv.Settings
        foreach ($src in @(@{ P = 'Pol.'; N = 'Stratégie (GPO)' }, @{ P = 'Rdp.'; N = 'Connexion RDP-Tcp' })) {
            $l = [pscustomobject]@{ Server = $srv.Name; Source = $src.N
                Idle = ConvertTo-LimitText $s["$($src.P)MaxIdleTime"]; Active = ConvertTo-LimitText $s["$($src.P)MaxConnectionTime"]; Disc = ConvertTo-LimitText $s["$($src.P)MaxDisconnectionTime"]
                IdleMin = $(if ($s["$($src.P)MaxIdleTime"]) { [double]$s["$($src.P)MaxIdleTime"] / 60000 }); DiscMin = $(if ($s["$($src.P)MaxDisconnectionTime"]) { [double]$s["$($src.P)MaxDisconnectionTime"] / 60000 })
                ActiveMin = $(if ($s["$($src.P)MaxConnectionTime"]) { [double]$s["$($src.P)MaxConnectionTime"] / 60000 })
                Note = $(if ($src.P -eq 'Rdp.' -and "$($s['Rdp.fInheritMaxIdleTime'])" -eq '1') { 'délais hérités du compte utilisateur' } elseif ($s["$($src.P)fResetBroken"] -eq '1') { 'fin de session au lieu de déconnexion' }) }
            if ($l.Idle -or $l.Active -or $l.Disc -or $l.Note) { [void]$limits.Add($l) }
        }
    }
    foreach ($c in @($Collections)) {
        $toMs = { param($m) if ($null -eq $m) { $null } else { [double]$m * 60000 } }
        [void]$limits.Add([pscustomobject]@{ Server = (@($c.Hosts) -join ', '); Source = "Collection « $($c.Name) »"; Idle = ConvertTo-LimitText (& $toMs $c.Idle); Active = ConvertTo-LimitText (& $toMs $c.Active); Disc = ConvertTo-LimitText (& $toMs $c.Disc)
            IdleMin = $(if ($c.Idle) { [double]$c.Idle }); DiscMin = $(if ($c.Disc) { [double]$c.Disc }); ActiveMin = $(if ($c.Active) { [double]$c.Active }); Note = $(if ($c.Error) { "réglages non lus : $($c.Error)" } else { (@($(if ($c.Broken) { "connexion interrompue : $($c.Broken)" }), $(if ($c.Redirections) { "redirections : $($c.Redirections)" }), $(if ($c.Monitors) { "$($c.Monitors) écran(s) max" }), $c.Profile) | Where-Object { $_ }) -join ' · ' }) })
    }
    if ($Ad -and ($null -ne $Ad.Idle -or $null -ne $Ad.Active -or $null -ne $Ad.Disc)) {
        [void]$limits.Add([pscustomobject]@{ Server = '(Active Directory)'; Source = "Compte $User"
            Idle = $(if ($null -ne $Ad.Idle) { if ([int]$Ad.Idle) { Format-Duration $Ad.Idle } else { 'aucune limite' } }); Active = $(if ($null -ne $Ad.Active) { if ([int]$Ad.Active) { Format-Duration $Ad.Active } else { 'aucune limite' } })
            Disc = $(if ($null -ne $Ad.Disc) { if ([int]$Ad.Disc) { Format-Duration $Ad.Disc } else { 'aucune limite' } })
            IdleMin = $(if ($Ad.Idle) { [double]$Ad.Idle }); DiscMin = $(if ($Ad.Disc) { [double]$Ad.Disc }); ActiveMin = $(if ($Ad.Active) { [double]$Ad.Active }); Note = 'onglet « Sessions » du compte' })
    }
    $limitList = { param($prop) (@($limits | Where-Object { $_.$prop -and $_.$prop -ne 'aucune limite' } | ForEach-Object { "$($_.Source) : $($_.$prop)" }) -join ' · ') }
    $settingAll = { param($n) @($Data | ForEach-Object { $_.Settings[$n] } | Where-Object { $null -ne $_ }) }

    $group = @{}; foreach ($r in $anom) { if (-not $group[$r.Category]) { $group[$r.Category] = New-Object System.Collections.ArrayList }; [void]$group[$r.Category].Add($r) }
    $last = { param($l) '{0:dd/MM à HH:mm}' -f ($l | Sort-Object End -Descending | Select-Object -First 1).End }

    if ($group['Redemarrage']) { $g = $group['Redemarrage']
        & $addF 'Redemarrage' 'err' $g.Count 'Redémarrage du serveur pendant la session' "La session était ouverte quand le serveur a redémarré : $((@($g | ForEach-Object { '{0:dd/MM HH:mm} {1}' -f $_.End, $_.ByText }) | Select-Object -Unique) -join ' ; ')." 'Planifier les redémarrages (mises à jour Windows, maintenance) hors des heures de travail du client et prévenir les utilisateurs. Un arrêt brutal (6008) se cherche du côté de l''hôte de virtualisation ou de l''alimentation.' }
    if ($group['Admin']) { $g = $group['Admin']
        $who = @($g | ForEach-Object { if ($_.By) { $_.By.User } else { $_.ByText } } | Sort-Object -Unique)
        & $addF 'Admin' 'err' $g.Count 'Déconnectée par un administrateur ou un script' "Une autre session a déconnecté celle de l'utilisateur : $($who -join ', '), dernière fois le $(& $last $g)." 'Voir avec la personne ou le script concerné (Gestionnaire de serveur, tsdiscon, logoff, script de maintenance). S''il s''agit d''un compte de service, chercher la tâche planifiée qui l''utilise.' }
    if ($group['AutrePoste']) { $g = $group['AutrePoste']
        $ips = @($g | ForEach-Object { if ($_.By -and $_.By.Address) { $_.By.Address } } | Where-Object { $_ } | Sort-Object -Unique)
        $single = @(& $settingAll 'Pol.fSingleSessionPerUser') + @(& $settingAll 'Srv.fSingleSessionPerUser')
        & $addF 'AutrePoste' 'err' $g.Count 'Même compte ouvert depuis un autre poste' "La session a été reprise par une nouvelle connexion du même compte$(if ($ips.Count) { " depuis $($ips -join ', ')" }) ($($g.Count) fois, dernière le $(& $last $g))$(if ($single -contains '1') { ' ; le serveur limite chaque compte à une seule session' })." 'Chaque personne doit avoir son propre compte : vérifier que le compte n''est pas partagé (collègue, deuxième PC, téléphone ou tablette, client RDP resté ouvert ailleurs).' }
    if ($group['Inactivite']) { $g = $group['Inactivite']; $lt = & $limitList 'Idle'
        & $addF 'Inactivite' 'warn' $g.Count 'Délai d''inactivité du serveur' "Le serveur a déconnecté la session après une période sans clavier ni souris ($($g.Count) fois, dernière le $(& $last $g)). $(if ($lt) { "Limites trouvées : $lt." } else { 'Aucune limite trouvée dans les réglages lus : chercher une stratégie utilisateur.' })" 'Si le client doit rester connecté sans activité, augmenter ou supprimer la limite « Définir une limite de temps pour les sessions actives mais inactives » (GPO, collection ou compte AD). Sinon, c''est le comportement voulu : prévenir le client.' }
    if ($group['DureeMax']) { $g = $group['DureeMax']; $lt = & $limitList 'Active'
        & $addF 'DureeMax' 'warn' $g.Count 'Durée maximale de session atteinte' "La session a atteint sa durée maximale ($($g.Count) fois). $(if ($lt) { "Limites trouvées : $lt." })" 'Augmenter ou supprimer la limite « Définir une limite de temps pour les sessions actives » (GPO, collection ou compte AD).' }
    if ($group['Memoire']) { $g = $group['Memoire']; $mem = @($Data | ForEach-Object { if ($_.Info) { "$($_.Name) : $($_.Info.FreeGo) Go libres sur $($_.Info.RamGo) Go" } }) -join ' · '
        & $addF 'Memoire' 'err' $g.Count 'Mémoire du serveur épuisée' "Le serveur n'avait plus assez de mémoire ($($g.Count) fois). Maintenant : $mem." 'Ajouter de la mémoire au serveur ou répartir les utilisateurs sur plus d''hôtes ; chercher l''application qui consomme (Gestionnaire des tâches, onglet Utilisateurs).' }
    if ($group['Refus']) { $g = $group['Refus']
        & $addF 'Refus' 'err' $g.Count 'Connexion refusée par le serveur' "$((@($g | ForEach-Object ByText) | Sort-Object -Unique) -join ' ; ')." 'Vérifier les droits de connexion (groupe Utilisateurs du Bureau à distance, collection) et les licences RDS.' }

    # Coupures sans raison : réseau ou client, avec les répétitions éventuelles.
    $cuts = @($anom | Where-Object { $_.Category -in 'Reseau', 'Client' })
    $patterns = New-Object System.Collections.ArrayList
    if ($cuts.Count) {
        $tc = Find-TimeCluster @($cuts | ForEach-Object End) 15  # controle-ok : objet avec sa propre valeur Count
        if ($tc -and $tc.Days -ge 3 -and $tc.Count -ge [math]::Max(3, [math]::Ceiling($cuts.Count / 2))) {
            $tasks = @(foreach ($srv in $Data) { foreach ($t in $srv.Tasks) { $d = [math]::Abs($t.Minute - $tc.Minute); if ([math]::Min($d, 1440 - $d) -le 20) { "$($t.Name) ($('{0:00}:{1:00}' -f [math]::Floor($t.Minute / 60), ($t.Minute % 60)) sur $($srv.Name))" } } })
            [void]$patterns.Add([pscustomobject]@{ Kind = 'Heure'; Text = "toujours vers $($tc.Text) ($($tc.Count) coupures sur $($tc.Days) jours différents)"; Tasks = $tasks })
        }
        $dur = @($cuts | Where-Object { $_.Start } | ForEach-Object { ($_.End - $_.Start).TotalMinutes })
        if ($dur.Count -ge 3) {
            $med = Get-Median $dur
            $near = @($dur | Where-Object { [math]::Abs($_ - $med) -le [math]::Max(2, $med * 0.05) })
            if ($med -ge 5 -and $near.Count -ge [math]::Max(3, [math]::Ceiling($dur.Count * 0.6))) { [void]$patterns.Add([pscustomobject]@{ Kind = 'Duree'; Text = "toujours après environ $(Format-Duration $med) de connexion ($($near.Count) coupures sur $($dur.Count))"; Tasks = @() }) }
        }
    }
    $ips = @($recs | Where-Object Address | Group-Object Address | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) ($($_.Count))" })
    $keep = @(& $settingAll 'Pol.KeepAliveEnable')
    $noKeep = $keep -notcontains '1'
    $hasGw = @($recs | Where-Object { $_.Gw.Count }).Count -gt 0

    # Événements du serveur présents à au moins la moitié des coupures.
    $coinc = @()
    if ($cuts.Count -ge 2) {
        $counts = @{}; $texts = @{}
        foreach ($r in $cuts) { foreach ($k in @($r.Sys | ForEach-Object Key | Sort-Object -Unique)) { $counts[$k] = 1 + [int]$counts[$k]; if (-not $texts[$k]) { $texts[$k] = ($r.Sys | Where-Object Key -eq $k | Select-Object -First 1).Text } } }
        $coinc = @($counts.Keys | Where-Object { $counts[$_] -ge 2 -and $counts[$_] -ge $cuts.Count / 2 } | Sort-Object { $counts[$_] } -Descending | ForEach-Object { "$($texts[$_]) ($($counts[$_]) coupures sur $($cuts.Count))" })
    }

    $net = $group['Reseau']; $cli = $group['Client']
    if ($net -or $cli) {
        $n = @($net).Count; $c = @($cli).Count
        $why = @()
        if ($n) { $why += "$n coupure(s) réseau$(if (@($net | Where-Object { $null -ne $_.Reco -and $_.Reco -le 300 }).Count) { ', suivies d''une reconnexion automatique en quelques secondes ou minutes : la liaison a été perdue puis rétablie' })" }
        if ($c) { $why += "$c fin(s) de connexion sans raison et sans reconnexion : fenêtre Bureau à distance fermée, PC en veille ou coupure côté client ; Windows ne permet pas de faire la différence" }
        $odd = @($cuts | Where-Object { $_.Code -gt 12 })
        if ($odd.Count) { $why += "$($odd.Count) avec un code non documenté par Microsoft ($((@($odd | ForEach-Object { '0x{0:X8}' -f $_.Code }) | Sort-Object -Unique) -join ', ')), souvent signalé lors de coupures réseau ou VPN" }
        # Erreurs de socket TCP relevées par le serveur au moment des coupures, comptées par type.
        $sock = @{}
        foreach ($r in $cuts) { foreach ($code in @($r.Core | ForEach-Object { [regex]::Matches("$_", 'socket TCP, erreur (\d+)') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)) { $sock[$code] = 1 + [int]$sock[$code] } }
        $sockText = @{ '121' = 'délai dépassé : le serveur n''a plus reçu de réponse du client (liaison perdue en route, perte de paquets)'
                       '64'  = 'connexion fermée côté réseau du client (lien coupé, VPN ou équipement réseau qui réinitialise la connexion)'
                       '10054' = 'connexion réinitialisée par le client ou un équipement réseau'; '10060' = 'délai dépassé' }
        if ($sock.Count) {
            $why += 'erreurs réseau relevées par le serveur : ' + ((@($sock.Keys | Sort-Object { $sock[$_] } -Descending | ForEach-Object { "erreur $_ à $($sock[$_]) coupure(s), $(if ($sockText[$_]) { $sockText[$_] } else { 'erreur réseau Windows' })" })) -join ' ; ')
        } else {
            $coreMsgs = @($cuts | ForEach-Object { $_.Core } | Where-Object { $_ } | Select-Object -Unique -First 3)
            if ($coreMsgs.Count) { $why += "erreurs du protocole relevées : $($coreMsgs -join ' | ')" }
        }
        # Coupures sans aucune erreur côté serveur : le client a fermé la connexion, sa raison est dans le journal du PC.
        $clean = @($cuts | Where-Object { -not @($_.Core | Where-Object { "$_" -match 'socket TCP, erreur|0x80070040|0x80070079' }).Count })
        if ($cuts.Count -ge 5 -and $clean.Count -ge $cuts.Count * 0.6) {
            $why += "$($clean.Count) coupure(s) sur $($cuts.Count) sans aucune erreur réseau côté serveur : c'est le PC du client qui a fermé la connexion ; la raison est enregistrée sur ce PC (journal du client Bureau à distance), pas sur le serveur"
            $script:RdsClientSide = $true
        } else { $script:RdsClientSide = $false }
        $quick = @($cuts | Where-Object { $null -ne $_.Reco -and $_.Reco -le 300 } | ForEach-Object Reco)
        if ($quick.Count -ge 3) { $why += "reconnexion automatique en général $(Format-Duration ((Get-Median $quick) / 60)) après la coupure : micro-coupures de la liaison, pas une panne longue" }
        $cutDays = @($cuts | ForEach-Object { $_.End.Date } | Sort-Object -Unique).Count
        if ($cuts.Count -ge 5) { $why += "$([math]::Round($cuts.Count / [math]::Max(1, $cutDays), 1)) coupure(s) par jour en moyenne sur $cutDays jour(s) concerné(s)" }
        foreach ($p in $patterns) { $why += $p.Text }
        if ($cuts.Count -ge 5 -and -not ($patterns | Where-Object Kind -eq 'Heure')) { $why += 'à toute heure de la journée : ce n''est pas une tâche ou une coupure programmée' }
        if ($coinc.Count) { $why += "sur le serveur au même moment : $($coinc -join ' | ')" }
        elseif ($cuts.Count -ge 5) { $why += 'aucun événement du système du serveur ne revient au moment des coupures (ni carte réseau, ni service, ni ressource)' }
        # Réseaux d'où se connecte le client (préfixe /24) et coupures sur chacun.
        $nets = @($cuts | Where-Object Address | Group-Object { if ("$($_.Address)" -match '^(\d+\.\d+\.\d+)\.\d+$') { "$($Matches[1]).x" } else { "$($_.Address)" } } | Sort-Object Count -Descending)
        if ($nets.Count) {
            $why += 'coupures par réseau du client : ' + ((@($nets | ForEach-Object { $a = @($_.Group | ForEach-Object Address | Sort-Object -Unique); "$(if ($a.Count -gt 1) { "$($_.Name) ($($a.Count) adresses différentes)" } else { $a[0] }) : $($_.Count)" })) -join ' ; ')
            $pool = $nets | Where-Object { @($_.Group | ForEach-Object Address | Sort-Object -Unique).Count -ge 5 } | Select-Object -First 1
            if ($pool) { $why += "sur $($pool.Name), l'adresse change d'un jour à l'autre : adresses attribuées automatiquement, typique d'un VPN ou du réseau d'un autre site" }
            if ($nets.Count -ge 2 -and $nets[1].Count -ge 2) { $why += 'les coupures arrivent sur plusieurs réseaux : la cause n''est pas propre à un réseau, elle suit l''utilisateur (compte, session, moyen de connexion) ou vient du côté du serveur (voir la comparaison avec les autres utilisateurs)' }
        }
        $sol = @()
        $hour = $patterns | Where-Object Kind -eq 'Heure' | Select-Object -First 1
        if ($hour) { $sol += "coupure à heure fixe : chercher ce qui se passe à cette heure-là$(if ($hour.Tasks.Count) { " (tâches planifiées du serveur à la même heure : $($hour.Tasks -join ', '))" }) : sauvegarde, redémarrage de la box ou du pare-feu, renouvellement du VPN, mise en veille programmée du PC client" }
        if ($patterns | Where-Object Kind -eq 'Duree') { $sol += 'coupure après une durée fixe : délai de session d''un pare-feu, d''un VPN (renégociation) ou d''un répartiteur de charge entre le client et le serveur ; l''allonger ou activer la connexion persistante' }
        if ($noKeep -and $cuts.Count) { $sol += 'activer la connexion persistante côté serveur (GPO « Configurer l''intervalle de connexion persistante », 1 minute) : évite qu''un pare-feu ou une box coupe une connexion jugée inactive' }
        if ($coinc.Count) { $sol += 'traiter l''événement du serveur qui coïncide avec les coupures (carte réseau, pilote, ressource)' }
        if ($sock['121'] -or $sock['64']) { $sol += "comparer les heures des coupures (chronologie ci-dessous) avec les journaux du pare-feu ou du VPN : une déconnexion du tunnel ou de la liaison Internet à la même minute désigne le coupable" }
        if ($script:RdsClientSide) { $sol += 'commencer par le PC du client, puisque c''est lui qui ferme la connexion : XPhare › Diagnostic › thème « Bureau à distance » lit la raison de chaque déconnexion enregistrée par le client Windows (réseau, délai, sécurité…) et l''explique' }
        $sol += 'sur le PC du client, lancer XPhare › Diagnostic › symptôme « Le Bureau à distance se déconnecte » et la Surveillance du réseau avec ce serveur comme cible : elle indique si la coupure vient du PC, de la box ou d''Internet'
        if ($hasGw) { $sol += 'les connexions passent par une passerelle RD : comparer avec son journal (code d''erreur de chaque session dans la chronologie)' }
        $title = if ($n -ge $c) { 'Coupures réseau entre le client et le serveur' } else { 'Fins de connexion côté client, sans raison donnée par le serveur' }
        & $addF $(if ($n -ge $c) { 'Reseau' } else { 'Client' }) $(if ($n + $c -ge 3) { 'err' } else { 'warn' }) ($n + $c) $title (($why -join ' ; ') + '.') ((($sol | ForEach-Object { $_.Substring(0, 1).ToUpper() + $_.Substring(1) }) -join '. ') + '.')
    }

    # Comparaison avec les autres utilisateurs du serveur : le problème est-il commun, généralisé ou propre à ce compte ?
    $others = New-Object System.Collections.ArrayList
    $userDays = if ($activity[$key]) { $activity[$key].Days.Count } else { @($recs | ForEach-Object { $_.End.Date } | Sort-Object -Unique).Count }
    $byUser = @{}
    foreach ($o in $otherCuts) { if (-not $byUser[$o.Key]) { $byUser[$o.Key] = New-Object System.Collections.ArrayList }; [void]$byUser[$o.Key].Add($o) }
    foreach ($k in @($activity.Keys)) {
        if ($k -eq $key) { continue }
        $a = $activity[$k]; $nDays = $a.Days.Count   # pas $days : PowerShell ignore la casse et écraserait $Days
        $n = if ($byUser[$k]) { $byUser[$k].Count } else { 0 }
        [void]$others.Add([pscustomobject]@{ Key = $k; User = $a.User; Days = $nDays; Cuts = $n; Rate = [math]::Round($n / [math]::Max(1, $nDays), 2); Nets = @($a.Nets.Keys | Sort-Object); Simul = 0 })
    }
    $oIndex = @{}; foreach ($o in $others) { $oIndex[$o.Key] = $o }
    foreach ($r in $cuts) {
        $same = @($otherCuts | Where-Object { $_.Server -eq $r.Server -and [math]::Abs(($_.Time - $r.End).TotalSeconds) -le 120 })
        $r | Add-Member -NotePropertyName Simul -NotePropertyValue @($same | ForEach-Object User | Sort-Object -Unique) -Force
        foreach ($k in @($same | ForEach-Object Key | Sort-Object -Unique)) { if ($oIndex[$k]) { $oIndex[$k].Simul++ } }
    }
    $uRate = [math]::Round($cuts.Count / [math]::Max(1, $userDays), 1)
    $active = @($others | Where-Object { $_.Days -ge 3 })
    if ($cuts.Count -ge 3 -and $active.Count) {
        $oRate = Get-Median @($active | ForEach-Object Rate)
        $sim = @($cuts | Where-Object { $_.Simul -and @($_.Simul).Count })
        $hit = @($active | Where-Object { $_.Rate -ge 1 })
        $uNets = @($cuts | ForEach-Object { if ("$($_.Address)" -match '^(\d+\.\d+\.\d+)\.\d+$') { "$($Matches[1]).x" } } | Where-Object { $_ } | Sort-Object -Unique)
        $peers = @($active | Where-Object { $p = $_; @($p.Nets | Where-Object { $uNets -contains $_ }).Count })
        $peerText = if ($peers.Count) { "sur le(s) même(s) réseau(x) que $User ($($uNets -join ', ')) : $($peers.Count) autre(s) compte(s), dont $(@($peers | Where-Object { $_.Rate -ge 1 }).Count) coupé(s) au moins une fois par jour" }
        $top = (@($active | Where-Object Simul | Sort-Object Simul -Descending | Select-Object -First 5 | ForEach-Object { "$($_.User) ($($_.Simul) fois)" })) -join ', '
        $fmt = { param($v) ('{0:0.#}' -f [double]$v) }
        if ($sim.Count / $cuts.Count -ge 0.5) {
            & $addF 'Commun' 'err' $sim.Count 'Coupures communes à plusieurs utilisateurs' "$($sim.Count) des $($cuts.Count) coupures de $User ont eu lieu à moins de 2 min d'une coupure d'un autre compte ($top) : la liaison est tombée pour plusieurs personnes en même temps." 'Chercher du côté commun à tous : liaison Internet ou VPN du site du serveur, pare-feu (journaux aux heures des coupures), hôte de virtualisation et carte réseau virtuelle du serveur. Le PC et le lieu de l''utilisateur ne sont pas en cause.'
        }
        elseif ($oRate -le $uRate / 3 -or $oRate -lt 0.3) {
            # Collègues sur les mêmes réseaux coupés eux aussi (moins souvent) : liaison imparfaite pour tous, aggravée pour ce compte.
            $peerCut = @($peers | Where-Object { $_.Rate -ge 1 } | Sort-Object Rate -Descending)
            $times = if ($peerCut.Count) { [math]::Round($uRate / [math]::Max(0.1, $peerCut[0].Rate), 0) }
            $few = if ($active.Count -lt 3) { " Comparaison faite sur seulement $($active.Count) autre(s) compte(s) régulier(s) : conclusion à confirmer." } else { '' }
            $redir = @($Collections | ForEach-Object { if ($_.Redirections) { "redirections de la collection « $($_.Name) » : $($_.Redirections)" }; if ($_.Profile) { $_.Profile } } | Where-Object { $_ })
            $raison = "$User : $(& $fmt $uRate) coupure(s) par jour de connexion. Les $($active.Count) autres utilisateurs réguliers du serveur : $(& $fmt $oRate) par jour en général, et seulement $($sim.Count) coupure(s) de $User coïncident avec celles d'un autre compte$(if ($peerText) { " ; $peerText" }). "
            $raison += if ($peerCut.Count) { "$(($peerCut | ForEach-Object { "$($_.User) ($(& $fmt $_.Rate) par jour)" }) -join ', '), sur les mêmes réseaux, est aussi coupé, mais pas aux mêmes moments : la liaison (VPN, Internet) n'est pas parfaite pour tout le monde, et $User est $times fois plus touchée.$few" }
                       else { "Le serveur et sa liaison fonctionnent pour les autres.$few" }
            $sol = if ($peerCut.Count) { 'Deux pistes à mener ensemble. A) La liaison commune : activer la connexion persistante, comparer les journaux du VPN et du pare-feu avec les heures des coupures, vérifier les pertes de la liaison Internet du site du serveur. B) Ce qui rend ce compte plus sensible, et le suit partout puisque le poste et le lieu ont changé : ' }
                   else { 'Si le poste, le lieu et le réseau ont déjà changé sans effet, chercher ce qui suit l''utilisateur partout. ' }
            $sol += '1) Son moyen de connexion : même fichier .rdp, même client VPN ou même passerelle où qu''elle soit ; le comparer à celui d''un collègue moins coupé, ou la faire se connecter avec celui d''un collègue. ' +
                    "2) Le contenu de sa session : redirections (imprimantes, lecteurs, presse-papiers, USB, webcam), plusieurs écrans, applications lourdes ou vidéo, qui chargent la liaison et la rendent plus sensible aux pertes ; tester une connexion sans redirections et sur un seul écran$(if ($redir.Count) { " ($($redir -join ' ; '))" }). " +
                    '3) Son compte : profil (disque de profil utilisateur, FSLogix) à recréer, stratégies propres à son compte ou à son groupe. ' +
                    'Test rapide : forcer le Bureau à distance en TCP sur son PC (XPhare › Diagnostic › Bureau à distance).'
            $title = if ($peerCut.Count) { 'Coupures bien plus fréquentes pour ce compte' } else { 'Coupures propres à ce compte' }
            & $addF 'Propre' 'err' $cuts.Count $title $raison $sol
        }
        else {
            & $addF 'Generalise' 'warn' $cuts.Count 'D''autres utilisateurs sont aussi coupés souvent' "$User : $(& $fmt $uRate) coupure(s) par jour ; autres utilisateurs réguliers : $(& $fmt $oRate) par jour en général ($($hit.Count) sur $($active.Count) coupés au moins une fois par jour), mais rarement aux mêmes moments ($($sim.Count) coïncidence(s))$(if ($peerText) { " ; $peerText" })." 'Problème de qualité de liaison qui coupe les connexions une à une : liaison Internet du site du serveur (saturation, pertes), VPN ou pare-feu (délais, inspection), carte réseau virtuelle du serveur. Vérifier la charge et les pertes de la liaison du site, et activer la connexion persistante.'
        }
    }

    # Effet d'un changement (date donnée par -Depuis, sinon mise en place de la connexion persistante) :
    # coupures par jour de connexion avant et après. Le jour du changement n'est compté ni avant ni après.
    $changeAt = $null; $changeWhat = $null
    if ($Change) { $changeAt = [datetime]$Change; $changeWhat = 'Changement indiqué' }
    else {
        foreach ($srv in $Data) {
            if ($srv.Settings['Pol.KeepAliveEnable'] -ne '1' -or -not $srv.Settings['Pol.KeyTime']) { continue }
            $kt = [datetime]::Parse($srv.Settings['Pol.KeyTime'], $null, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
            if (-not $changeAt -or $kt -gt $changeAt) { $changeAt = $kt; $changeWhat = "Connexion persistante activée sur $($srv.Name) (dernière modification des stratégies Bureau à distance)" }
        }
    }
    if ($changeAt -and $changeAt -gt (Get-Date).AddDays(-$Days) -and $changeAt -lt (Get-Date)) {
        $split = {
            param($k, $times)
            $d = if ($activity[$k]) { @($activity[$k].Days.Keys) } else { @() }
            $bd = @($d | Where-Object { $_ -lt $changeAt.Date }).Count; $ad2 = @($d | Where-Object { $_ -gt $changeAt.Date }).Count
            $bc = @($times | Where-Object { $_ -and $_.Date -lt $changeAt.Date }).Count; $ac = @($times | Where-Object { $_ -and $_.Date -gt $changeAt.Date }).Count
            [pscustomobject]@{ BeforeDays = $bd; AfterDays = $ad2; BeforeCuts = $bc; AfterCuts = $ac
                               Before = $(if ($bd) { $bc / $bd } else { $null }); After = $(if ($ad2) { $ac / $ad2 } else { $null }) }
        }
        $f1 = { param($v) if ($null -eq $v) { '?' } else { '{0:0.#}' -f [double]$v } }
        $me = & $split $key @($cuts | ForEach-Object End)
        $script:RdsPeersBetter = @()   # collègues dont les coupures ont au moins diminué de moitié
        $peerFx = @(foreach ($o in @($others | Where-Object { $_.Days -ge 3 })) {
            $fx = & $split $o.Key @($(if ($byUser[$o.Key]) { $byUser[$o.Key] | ForEach-Object Time }))
            if ($fx.BeforeDays -and $fx.AfterDays) {
                if ($fx.Before -ge 0.5 -and $fx.After -le $fx.Before / 2) { $script:RdsPeersBetter += , $o.User }
                "$($o.User) : $(& $f1 $fx.Before) puis $(& $f1 $fx.After) par jour"
            }
        })
        $when = '{0:dd/MM/yyyy à HH:mm}' -f $changeAt
        $base = "$changeWhat le $when. $User : $(& $f1 $me.Before) coupure(s) par jour avant ($($me.BeforeCuts) sur $($me.BeforeDays) jour(s) de connexion), $(& $f1 $me.After) après ($($me.AfterCuts) sur $($me.AfterDays) jour(s))"
        $peerLine = if ($peerFx.Count) { " Pour comparaison : $($peerFx -join ' ; ')." } else { '' }
        if ($me.AfterDays -lt 2 -or $me.BeforeDays -lt 2) {
            & $addF 'Effet' 'info' $me.AfterCuts "Effet du changement du $when : trop tôt pour juger" "$base.$peerLine Il faut au moins 2 jours de connexion de chaque côté (le jour du changement n'est pas compté)." "Relancer l'analyse après quelques jours de travail de $User, avec une période qui couvre l'avant et l'après (-Jours 14 ou plus)."
        }
        else {
            $drop = if ($me.Before) { 1 - $me.After / $me.Before } else { 0 }
            $pct = if ($me.Before) { '{0:+0;-0;0} %' -f (-100 * $drop) } else { '' }
            if (-not $me.Before) { $lvl = 'info'; $title = "Aucune coupure avant le $when"; $sol = 'Rien à comparer : le problème n''existait pas avant ce changement sur la période analysée.' }
            elseif ($drop -ge 0.5) { $lvl = 'ok'; $title = "Amélioration nette depuis le $when ($pct)"; $sol = "Le changement fonctionne. S'il reste des coupures, poursuivre les pistes ci-dessous pour les dernières ; relancer l'analyse dans une semaine pour confirmer." }
            elseif ($drop -ge 0.2) { $lvl = 'warn'; $title = "Amélioration partielle depuis le $when ($pct)"; $sol = 'Le changement aide mais ne suffit pas : le garder, et poursuivre les autres pistes (moyen de connexion, redirections, un seul écran, Bureau à distance en TCP sur le PC).' }
            else { $lvl = 'err'; $title = "Pas d'amélioration depuis le $when$(if ($pct) { " ($pct)" })"; $sol = 'Le changement n''a pas d''effet visible : la cause est ailleurs. Le garder (il ne gêne pas) et poursuivre les autres pistes (moyen de connexion, redirections, un seul écran, Bureau à distance en TCP sur le PC).' }
            # Collègues nettement améliorés alors que l'utilisateur ne l'est pas : le changement a réglé la part commune.
            $better = @($script:RdsPeersBetter)
            $peerNote = ''
            if ($better.Count -and $drop -lt 0.5) {
                $peerNote = " En revanche, les coupures de $($better -join ', ') ont au moins diminué de moitié : le changement a réglé la part commune de la liaison, et ce qui reste chez $User lui est propre."
                $sol = "Le garder : il a amélioré la situation de $($better -join ', '). Pour $User, la cause est propre à son poste, son moyen de connexion ou sa session : relever la raison des coupures sur son PC (XPhare › Diagnostic › thème Bureau à distance, qui lit les codes de déconnexion du client Windows), puis tester le fichier .rdp ou le profil VPN d'un collègue, une connexion sans redirections et sur un seul écran, et le Bureau à distance en TCP."
            }
            & $addF 'Effet' $lvl $me.AfterCuts $title "$base$(if ($pct) { ", soit $pct" }).$peerLine$peerNote$(if ($me.AfterDays -lt 4) { " Seulement $($me.AfterDays) jour(s) depuis le changement : à confirmer sur une période plus longue." })" $sol
        }
    }

    # Sessions déconnectées fermées automatiquement : travail en cours perdu.
    $closed = @($recs | Where-Object { $_.LogoffAfter -is [double] })
    if ($closed.Count) {
        $med = Get-Median @($closed | ForEach-Object LogoffAfter)
        $lt = & $limitList 'Disc'
        $short = $med -lt 60
        & $addF 'Fermeture' $(if ($short) { 'warn' } else { 'info' }) $closed.Count 'Sessions déconnectées fermées automatiquement' "Après une déconnexion, la session a été fermée par le serveur $($closed.Count) fois, généralement $(Format-Duration $med) plus tard : les applications ouvertes et le travail non enregistré ont été perdus. $(if ($lt) { "Limites trouvées : $lt." })" $(if ($short) { 'Limite des sessions déconnectées trop courte : la porter à quelques heures (GPO « Définir une limite de temps pour les sessions déconnectées », collection ou compte AD) pour que le client retrouve ses applications en se reconnectant.' } else { 'Délai raisonnable : rappeler au client d''enregistrer son travail et de se reconnecter rapidement après une coupure.' }) }

    if (@(& $settingAll 'Pol.fDisableAutoReconnect') -contains '1') { & $addF 'Reglage' 'warn' 1 'Reconnexion automatique désactivée' 'Une stratégie interdit la reconnexion automatique du client : la moindre coupure réseau oblige à se reconnecter à la main.' 'Désactiver la stratégie « Configurer la reconnexion automatique » (valeur : désactivée = reconnexion autorisée).' }

    $order = @{ err = 0; warn = 1; info = 2; ok = 3 }
    [pscustomobject]@{
        User = $User; Key = $key; Days = $Days; Servers = @($Data | ForEach-Object Name)
        Records = @($recs | Sort-Object End); Anomalies = $anom; Change = $changeAt; Findings = @($findings | Sort-Object { if ($_.Category -eq 'Effet') { 0 } else { 1 } }, { $order[$_.Level] }, { if ($_.Category -in 'Commun', 'Propre', 'Generalise') { 0 } else { 1 } }, { - $_.Count })
        Limits = @($limits); Patterns = @($patterns); Ips = $ips; KeepAlive = -not $noKeep; Ad = $Ad
        Others = @($others | Sort-Object Rate, Cuts -Descending); UserRate = $uRate; UserDays = $userDays
        Missing = @($Data | ForEach-Object { foreach ($m in $_.Missing) { "$($_.Name) · $m" } })
        Logons = @($Data | ForEach-Object { $_.Events } | Where-Object { $_.Log -like '*LocalSessionManager*' -and $_.Id -in 21, 25 -and (ConvertTo-UserKey $_.Data['User']) -eq $key }).Count
    }
}
#endregion

#region Rapport
# Mise en forme commune aux rapports (serveur et poste).
$ReportCss = @'
:root{--red:#0067C0;--ink:#16161a;--mut:#6b6b75;--line:#e4e4e8;--bg:#fafafb;--warn:#c77700;--ok:#1d8a4a}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.5 Segoe UI,Arial,sans-serif}
main{max-width:1180px;margin:0 auto;padding:28px 18px 60px}
header{display:flex;justify-content:space-between;align-items:flex-end;border-bottom:3px solid var(--red);padding-bottom:14px;margin-bottom:22px;gap:16px;flex-wrap:wrap}
.brand{font:700 13px Consolas,monospace;letter-spacing:.08em}.brand i{color:var(--red);font-style:normal;margin-left:6px}
h1{margin:6px 0 0;font-size:26px}h2{font-size:17px;margin:34px 0 12px;display:flex;gap:10px;align-items:center}h2 b{font:700 11px Consolas,monospace;color:var(--red)}
.meta{color:var(--mut);font-size:12.5px;text-align:right}
.card{background:#fff;border:1px solid var(--line);border-left:4px solid var(--mut);border-radius:6px;padding:14px 18px;margin:10px 0}
.card.err{border-left-color:var(--red)}.card.warn{border-left-color:var(--warn)}.card.ok{border-left-color:var(--ok)}
.card h3{margin:0 0 8px;font-size:15.5px;display:flex;justify-content:space-between;gap:12px}
.tag{font:700 10px Consolas,monospace;padding:2px 7px;border-radius:3px;background:#eee;color:var(--mut);white-space:nowrap;align-self:flex-start}
.err .tag{background:#fde8e7;color:var(--red)}.warn .tag{background:#fff2dc;color:var(--warn)}.ok .tag{background:#e3f4ea;color:var(--ok)}
.card p{margin:4px 0}.card p b{display:inline-block;min-width:74px;color:var(--mut);font-weight:600}
.stats{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px}
.stat{background:#fff;border:1px solid var(--line);border-radius:6px;padding:12px 14px}.stat div{font-size:24px;font-weight:700}.stat span{color:var(--mut);font-size:12px}
.bars{display:flex;align-items:flex-end;gap:3px;height:110px;background:#fff;border:1px solid var(--line);border-radius:6px;padding:10px 10px 0;overflow-x:auto}
.bar{flex:1;min-width:18px;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;height:100%;font-size:10px;color:var(--mut)}
.bar i{display:block;width:100%;background:var(--red);border-radius:2px 2px 0 0;min-height:1px}.bar i.z{background:var(--line)}.bar span{padding:3px 0;white-space:nowrap}
.tw{overflow-x:auto;background:#fff;border:1px solid var(--line);border-radius:6px}
table{border-collapse:collapse;width:100%;font-size:12.5px}th,td{padding:7px 9px;border-bottom:1px solid var(--line);text-align:left;vertical-align:top}
th{background:#f3f3f5;font-weight:600;white-space:nowrap}tr.err td:first-child{border-left:3px solid var(--red)}tr.warn td:first-child{border-left:3px solid var(--warn)}tr.ok td:first-child{border-left:3px solid var(--ok)}
td small{color:var(--mut);display:block}.nowrap{white-space:nowrap}
ul{margin:6px 0;padding-left:20px}.note{color:var(--mut);font-size:12.5px}
@media print{body{background:#fff}.card,.stat,.tw,.bars{break-inside:avoid}}
'@

function Export-RdsReport($A, [string]$Dir) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $file = Join-Path $Dir ('Analyse_RDS_{0}_{1:yyyyMMdd_HHmm}.html' -f ($A.Key -replace '[^\w.-]', '_'), (Get-Date))
    $badge = @{ err = 'ERREUR'; warn = 'À VÉRIFIER'; info = 'INFO'; ok = 'OK' }
    $sb = New-Object Text.StringBuilder
    $w = { param($s) [void]$sb.AppendLine($s) }
    & $w @"
<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Analyse RDS · $(Enc $A.User)</title>
<style>
$ReportCss
</style></head><body><main>
<header><div><div class="brand">XPhare<i>&#9632;</i></div><h1>Déconnexions Bureau à distance · $(Enc $A.User)</h1></div>
<div class="meta">$(if ($A.Ad -and $A.Ad.Name) { "$(Enc $A.Ad.Name)<br>" })Serveur(s) : $(Enc ($A.Servers -join ', '))<br>Période : $($A.Days) jours · généré le $('{0:dd/MM/yyyy à HH:mm}' -f (Get-Date))</div></header>
"@
    $recs = @($A.Records); $anom = @($A.Anomalies)
    & $w '<h2><b>01</b>Verdict</h2>'
    if (-not $recs.Count) {
        & $w "<div class=""card warn""><h3>Aucune session de $(Enc $A.User) trouvée<span class=""tag"">À VÉRIFIER</span></h3><p>Aucune ouverture ni déconnexion de ce compte dans les journaux de $(Enc ($A.Servers -join ', ')) ces $($A.Days) jours. Vérifier le nom du compte, ou lancer l'analyse sur l'hôte de session où l'utilisateur se connecte (paramètre -Serveurs).</p></div>"
    }
    elseif (-not $A.Findings.Count) {
        & $w "<div class=""card ok""><h3>Aucune déconnexion anormale<span class=""tag"">OK</span></h3><p>Les $($recs.Count) fin(s) de session de la période ont été demandées par l'utilisateur. Si le client se plaint encore, l'interruption n'atteint pas le serveur : analyser son PC (XPhare › Diagnostic › « Le Bureau à distance se déconnecte »).</p></div>"
    }
    foreach ($f in $A.Findings) {
        & $w "<div class=""card $($f.Level)""><h3>$(Enc $f.Cause)$(if ($f.Count -gt 0 -and $f.Category -ne 'Reglage') { " · $($f.Count) fois" })<span class=""tag"">$($badge[$f.Level])</span></h3><p><b>Raison</b> $(Enc $f.Raison)</p><p><b>Solution</b> $(Enc $f.Solution)</p></div>"
    }

    & $w '<h2><b>02</b>En chiffres</h2><div class="stats">'
    & $w "<div class=""stat""><div>$($A.Logons)</div><span>connexions et reconnexions</span></div>"
    & $w "<div class=""stat""><div>$($anom.Count)</div><span>fins de session anormales</span></div>"
    & $w "<div class=""stat""><div>$(@($recs | Where-Object { $null -ne $_.Reco -and $_.Reco -le 300 }).Count)</div><span>reconnexions automatiques</span></div>"
    & $w "<div class=""stat""><div>$(@($recs | Where-Object { $_.LogoffAfter -is [double] }).Count)</div><span>sessions fermées après déconnexion</span></div>"
    & $w '</div>'
    if ($anom.Count) {
        $start = (Get-Date).Date.AddDays(-$A.Days)
        $byDay = @{}; foreach ($r in $anom) { $k = $r.End.Date; $byDay[$k] = 1 + [int]$byDay[$k] }
        $max = [math]::Max(1, ($byDay.Values | Measure-Object -Maximum).Maximum)
        & $w '<p class="note">Fins de session anormales par jour</p><div class="bars">'
        for ($d = $start; $d -le (Get-Date).Date; $d = $d.AddDays(1)) {
            $v = [int]$byDay[$d]
            & $w "<div class=""bar"" title=""$('{0:dddd dd/MM}' -f $d) : $v""><span>$(if ($v) { $v })</span><i class=""$(if (-not $v) { 'z' })"" style=""height:$([math]::Max(2, [int](80 * $v / $max)))px""></i><span>$('{0:dd/MM}' -f $d)</span></div>"
        }
        & $w '</div>'
        $byHour = @{}; foreach ($r in $anom) { $byHour[$r.End.Hour] = 1 + [int]$byHour[$r.End.Hour] }
        $max = [math]::Max(1, ($byHour.Values | Measure-Object -Maximum).Maximum)
        & $w '<p class="note">Par heure de la journée</p><div class="bars">'
        for ($h = 0; $h -lt 24; $h++) { $v = [int]$byHour[$h]; & $w "<div class=""bar"" title=""$h h : $v""><span>$(if ($v) { $v })</span><i class=""$(if (-not $v) { 'z' })"" style=""height:$([math]::Max(2, [int](80 * $v / $max)))px""></i><span>$($h)h</span></div>" }
        & $w '</div>'
    }

    & $w '<h2><b>03</b>Chronologie</h2>'
    if ($recs.Count) {
        & $w '<div class="tw"><table><tr><th>Fin</th><th>Serveur · session</th><th>Adresse du client</th><th>Connectée depuis</th><th>Cause</th><th>Raison</th><th>Ensuite</th><th>Au même moment</th></tr>'
        foreach ($r in ($recs | Sort-Object End -Descending)) {
            $lvl = $Categories[$r.Category].Level
            $after = @()
            if ($null -ne $r.Reco) { $after += "reconnectée après $(Format-Duration ($r.Reco / 60))" }
            if ($r.LogoffAfter -is [double]) { $after += "fermée par le serveur $(Format-Duration $r.LogoffAfter) plus tard" } elseif ($r.LogoffAfter) { $after += "perdue ($($r.LogoffAfter))" }
            $same = @(@(@($(if ($r.Simul -and @($r.Simul).Count) { "AUSSI COUPÉS : $(@($r.Simul) -join ', ')" })) + @($r.Core) + @($r.Gw) + @($r.Sys | ForEach-Object Text | Select-Object -First 3)) | Where-Object { $_ })
            & $w ("<tr class=""$lvl""><td class=""nowrap"">$('{0:ddd dd/MM HH:mm:ss}' -f $r.End)</td><td>$(Enc $r.Server) · $(Enc $r.Session)</td><td>$(Enc $r.Address)</td>" +
                  "<td class=""nowrap"">$(if ($r.Start) { "$(Format-Duration ($r.End - $r.Start).TotalMinutes)<small>$('{0:dd/MM HH:mm}' -f $r.Start)</small>" } else { '<small>avant la période</small>' })</td>" +
                  "<td>$(Enc $Categories[$r.Category].Title)</td><td>$(Enc $r.ByText)</td><td>$(Enc ($after -join ' · '))</td><td>$(if ($same.Count) { '<small>' + (($same | ForEach-Object { Enc $_ }) -join '<br>') + '</small>' })</td></tr>")
        }
        & $w '</table></div>'
    } else { & $w '<p class="note">Aucune session sur la période.</p>' }

    & $w '<h2><b>04</b>Comparaison avec les autres utilisateurs</h2>'
    $oth = @($A.Others | Where-Object { $_.Days -ge 1 })
    if ($oth.Count) {
        & $w "<p class=""note"">$(Enc $A.User) : $('{0:0.#}' -f $A.UserRate) coupure(s) par jour sur $($A.UserDays) jour(s) de connexion. Coupure = déconnexion sans raison connue ni fermeture de session ; « au même moment » = à moins de 2 min d'une coupure de $(Enc $A.User).</p>"
        & $w '<div class="tw"><table><tr><th>Utilisateur</th><th>Jours connectés</th><th>Coupures</th><th>Par jour</th><th>Au même moment</th><th>Réseaux</th></tr>'
        foreach ($o in ($oth | Select-Object -First 40)) {
            $cls = if ($o.Simul -ge 3) { 'err' } elseif ($o.Rate -ge 1) { 'warn' } else { '' }
            & $w "<tr class=""$cls""><td>$(Enc $o.User)</td><td>$($o.Days)</td><td>$($o.Cuts)</td><td>$('{0:0.##}' -f $o.Rate)</td><td>$(if ($o.Simul) { $o.Simul })</td><td>$(Enc ($o.Nets -join ', '))</td></tr>"
        }
        & $w '</table></div>'
        if ($oth.Count -gt 40) { & $w "<p class=""note"">… et $($oth.Count - 40) autre(s) compte(s).</p>" }
    } else { & $w '<p class="note">Aucun autre utilisateur sur ce(s) serveur(s) pendant la période : pas de comparaison possible.</p>' }

    & $w '<h2><b>05</b>Réglages des sessions</h2>'
    if ($A.Limits.Count) {
        & $w '<div class="tw"><table><tr><th>Source</th><th>Serveur</th><th>Session inactive</th><th>Session active</th><th>Session déconnectée</th><th>Remarque</th></tr>'
        foreach ($l in $A.Limits) { & $w "<tr><td>$(Enc $l.Source)</td><td>$(Enc $l.Server)</td><td>$(Enc $l.Idle)</td><td>$(Enc $l.Active)</td><td>$(Enc $l.Disc)</td><td>$(Enc $l.Note)</td></tr>" }
        & $w '</table></div>'
    } else { & $w '<p class="note">Aucune limite de temps trouvée dans les stratégies, la connexion RDP-Tcp, les collections ni le compte AD.</p>' }
    & $w "<p class=""note"">Chaque source est affichée séparément : quand plusieurs s'appliquent, la stratégie de groupe l'emporte en général, mais l'outil ne calcule pas la valeur effective. Connexion persistante (KeepAlive) : $(if ($A.KeepAlive) { 'activée par stratégie' } else { 'non configurée par stratégie' }).</p>"

    & $w '<h2><b>06</b>Méthode et limites</h2><ul class="note">'
    & $w '<li>Sources : journaux « LocalSessionManager » (ouvertures 21, fermetures 23, déconnexions 24, reconnexions 25, auteur 39, raison 40), « RdpCoreTS » (erreurs du protocole), passerelle RD (302, 303) et Système, lus en lecture seule.</li>'
    & $w '<li>Le code raison 0 signifie que le serveur n''a reçu aucune explication : fermeture de la fenêtre, mise en veille du PC ou coupure réseau. Une reconnexion automatique ou une erreur du protocole à ±60 s désigne la coupure réseau ; sinon l''outil ne peut pas trancher et l''indique.</li>'
    & $w '<li>Les événements « au même moment » sont ceux du serveur à ±2 min ; une coïncidence n''est retenue comme piste que si elle revient à au moins la moitié des coupures.</li>'
    & $w '<li>Côté client (Wi-Fi, box, VPN), lancer XPhare sur le PC de l''utilisateur.</li>'
    foreach ($m in $A.Missing) { & $w "<li>Non lu : $(Enc $m)</li>" }
    & $w '</ul></main></body></html>'
    [IO.File]::WriteAllText($file, $sb.ToString(), (New-Object Text.UTF8Encoding $true))
    $file
}

function Write-RdsSummary($A) {
    Write-Host ''
    Write-Host "  Utilisateur : $($A.User)   ·   $($A.Logons) connexion(s), $(@($A.Anomalies).Count) fin(s) de session anormale(s) en $($A.Days) jours" -ForegroundColor White
    if (-not @($A.Records).Count) { Write-Host "  Aucune session de ce compte sur $($A.Servers -join ', ')." -ForegroundColor Yellow; return }
    if (-not $A.Findings.Count) { Write-Host '  Aucune déconnexion anormale : toutes demandées par l''utilisateur.' -ForegroundColor Green; return }
    foreach ($f in $A.Findings) {
        $c = switch ($f.Level) { 'err' { 'Red' } 'warn' { 'Yellow' } 'ok' { 'Green' } default { 'Gray' } }
        Write-Host ''
        Write-Host "  ■ $($f.Cause)$(if ($f.Count -gt 0 -and $f.Category -ne 'Reglage') { " · $($f.Count) fois" })" -ForegroundColor $c
        Write-Host "    Raison   : $($f.Raison)" -ForegroundColor Gray
        Write-Host "    Solution : $($f.Solution)" -ForegroundColor Gray
    }
}
#endregion

#region Mode poste : connexions Bureau à distance de ce PC vers un serveur
# Raison de déconnexion écrite par le client Windows (événement 1026). Codes publiés par Microsoft ; les autres sont
# dits « non documentés » plutôt qu'interprétés.
$RdpClientCodes = @{
    0 = 'aucune raison donnée'; 1 = 'déconnexion demandée sur ce PC (fenêtre fermée ou « Déconnecter »)'; 2 = 'session déconnectée depuis le serveur par l''utilisateur'
    3 = 'session coupée par le serveur (délai, administrateur, même compte connecté ailleurs)'
    260 = 'nom du serveur introuvable (DNS)'; 262 = 'mémoire insuffisante sur le PC'; 264 = 'délai dépassé : le serveur ne répondait plus'
    516 = 'connexion au serveur impossible (éteint, port fermé, pare-feu ou VPN coupé)'; 518 = 'mémoire insuffisante sur le PC'; 520 = 'serveur introuvable'
    772 = 'envoi impossible sur le réseau'; 776 = 'adresse du serveur invalide'; 1028 = 'réception impossible sur le réseau'
    1030 = 'erreur de sécurité (certificat, chiffrement)'; 1032 = 'erreur interne du client'; 1286 = 'méthode de chiffrement refusée'
    1288 = 'nom du serveur introuvable (DNS)'; 1540 = 'serveur introuvable'; 1542 = 'informations de sécurité du serveur invalides'
    1796 = 'délai dépassé'; 2052 = 'adresse IP invalide'; 2056 = 'erreur de licence du serveur'; 2308 = 'connexion coupée pendant la session'
    2310 = 'erreur de sécurité interne'; 2312 = 'délai de licence dépassé'; 2566 = 'erreur de sécurité interne'; 2822 = 'erreur de chiffrement'
    3078 = 'erreur de déchiffrement'; 3080 = 'erreur de décompression'
}
$RdpNetCodes = @(264, 772, 1028, 1796, 2308)

$ClientCategories = [ordered]@{
    Veille      = @{ Title = 'Mise en veille du PC';                         Level = 'err' }
    WiFi        = @{ Title = 'Wi-Fi déconnecté';                             Level = 'err' }
    ReseauPerdu = @{ Title = 'Réseau ou VPN perdu sur le PC';                Level = 'err' }
    Reseau      = @{ Title = 'Liaison perdue au-delà du PC';                  Level = 'err' }
    ServeurFin  = @{ Title = 'Session coupée par le serveur';                Level = 'warn' }
    Echec       = @{ Title = 'Connexion impossible';                         Level = 'err' }
    Inconnu     = @{ Title = 'Déconnexion à raison non documentée';          Level = 'warn' }
    Utilisateur = @{ Title = 'Déconnexion demandée sur le PC';               Level = 'ok' }
    Etape       = @{ Title = 'Étape de connexion (puis connecté)';           Level = 'ok' }
}

# Événements du poste (lecture locale) : données lues par ToXml, comme pour le serveur.
function Read-LocalEvents([string]$Log, $Ids, $Levels, [int]$Days, [string]$Provider, [switch]$Message, $Missing) {
    $f = @{ LogName = $Log; StartTime = (Get-Date).AddDays(-$Days) }
    if ($Ids) { $f.Id = $Ids }; if ($Levels) { $f.Level = $Levels }; if ($Provider) { $f.ProviderName = $Provider }
    $ev = @()
    try { $ev = @(Get-WinEvent -FilterHashtable $f -ErrorAction Stop) }
    catch { if ("$($_.FullyQualifiedErrorId)" -notlike 'NoMatching*' -and $null -ne $Missing) { [void]$Missing.Add("$Log : $($_.Exception.Message)") } }
    foreach ($e in $ev) {
        $d = @{}
        try {
            $x = [xml]$e.ToXml()
            $ud = $x.Event.UserData
            if ($ud -is [Xml.XmlElement] -and $ud.FirstChild) { foreach ($n in $ud.FirstChild.ChildNodes) { if ($n -is [Xml.XmlElement]) { $d[$n.LocalName] = $n.InnerText } } }
            $ed = $x.Event.EventData
            if ($ed -is [Xml.XmlElement]) { $i = 0; foreach ($n in $ed.ChildNodes) { if ($n -is [Xml.XmlElement]) { $k = $n.GetAttribute('Name'); if (-not $k) { $k = "$i" }; $d[$k] = $n.InnerText; $i++ } } }
        } catch {}
        $msg = ''
        if ($Message) { try { $msg = (("$($e.Message)" -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 3) -join ' ') } catch {} }
        [pscustomobject]@{ Log = $Log; Id = [int]$e.Id; Time = $e.TimeCreated; Level = [int]$e.Level; Provider = "$($e.ProviderName)"; Data = $d; Message = $msg }
    }
}

function Read-ClientData([int]$Days) {
    $missing = New-Object System.Collections.ArrayList
    $ev = New-Object System.Collections.ArrayList
    $add = { param($list) foreach ($e in @($list)) { if ($e) { [void]$ev.Add($e) } } }
    Write-Host '  Lecture des journaux du client Bureau à distance…' -ForegroundColor Gray
    & $add (Read-LocalEvents 'Microsoft-Windows-TerminalServices-RDPClient/Operational' @(1024, 1025, 1026, 1027, 1102, 1103, 1104, 1105, 1107, 226) $null $Days -Message -Missing $missing)
    Write-Host '  Lecture des journaux du réseau et de l''alimentation…' -ForegroundColor Gray
    & $add (Read-LocalEvents 'Microsoft-Windows-WLAN-AutoConfig/Operational' @(8001, 8003) $null $Days -Message -Missing $missing)
    & $add (Read-LocalEvents 'Microsoft-Windows-NetworkProfile/Operational' @(10000, 10001) $null $Days -Missing $missing)
    & $add (Read-LocalEvents 'System' @(42, 107) $null $Days 'Microsoft-Windows-Kernel-Power' -Message)
    & $add (Read-LocalEvents 'System' $null @(1, 2, 3) $Days -Message)
    [pscustomobject]@{ Events = @($ev); Missing = @($missing) }
}

# État actuel du poste : cartes réseau, Wi-Fi, économie d'énergie, VPN, transport du Bureau à distance, mise en veille.
# Texte de netsh, lu octet par octet : Windows 11 26H2 l'écrit en UTF-8 (espaces insécables avant les deux-points), les
# versions plus anciennes dans la page de codes de la console. Lu comme l'un ou l'autre, le signal et le canal étaient vides.
function Get-NetshLines([string]$Arguments) {
    $i = New-Object Diagnostics.ProcessStartInfo (Join-Path $env:SystemRoot 'System32\netsh.exe'), $Arguments
    $i.UseShellExecute = $false; $i.RedirectStandardOutput = $true; $i.CreateNoWindow = $true
    $p = $null; $m = New-Object IO.MemoryStream
    try {
        $p = [Diagnostics.Process]::Start($i)
        $p.StandardOutput.BaseStream.CopyTo($m)
        [void]$p.WaitForExit(5000)
        $b = $m.ToArray()
        $t = try { (New-Object Text.UTF8Encoding $false, $true).GetString($b) }
             catch { [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage).GetString($b) }
        $t.Replace([string][char]0xA0, ' ') -split '\r?\n'
    }
    catch { }
    finally { $m.Dispose(); if ($p) { $p.Dispose() } }
}

function Get-ClientSnapshot {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($l, $v, $s) [void]$rows.Add([pscustomobject]@{ Label = $l; Value = "$v"; State = $s }) }
    $up = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up')
    $phys = @($up | Where-Object { $_.HardwareInterface -and $_.InterfaceDescription -notmatch 'loopback|npcap' })
    foreach ($a in $phys) { & $add "Carte réseau « $($a.Name) »" "$($a.InterfaceDescription) · $($a.LinkSpeed)" 'ok' }
    $vpn = @($up | Where-Object { $_.InterfaceDescription -match 'VPN|TAP-|WireGuard|Fortinet|AnyConnect|PANGP|GlobalProtect|SonicWall|Wintun|TUN|Sophos|Stormshield' })
    & $add 'VPN connecté' $(if ($vpn.Count) { ($vpn | ForEach-Object InterfaceDescription) -join ', ' } else { 'aucun' }) 'info'
    $wl = (Get-NetshLines 'wlan show interfaces') -join "`n"
    $wifiSig = $null
    if ($wl -match '(?m)^\s*SSID\s*:\s*(.+)$') {
        $ssid = $Matches[1].Trim()
        $wifiSig = if ($wl -match 'Signal\s*:\s*(\d+)\s*%') { [int]$Matches[1] }
        $radio = if ($wl -match '(?m)^\s*(Type de radio|Radio type)\s*:\s*(.+)$') { $Matches[2].Trim() }
        $chan = if ($wl -match '(?m)^\s*(Canal|Channel)\s*:\s*(\d+)') { [int]$Matches[2] }
        & $add 'Wi-Fi' "« $ssid » · signal $wifiSig % · $radio$(if ($chan) { " · canal $chan ($(if ($chan -le 14) { '2,4 GHz' } else { '5 ou 6 GHz' }))" })" $(if ($wifiSig -and $wifiSig -lt 60) { 'warn' } else { 'ok' })
    }
    $classKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
    foreach ($a in $phys) {
        $k = Get-ChildItem $classKey -ErrorAction SilentlyContinue | Where-Object { (Get-ItemProperty $_.PSPath -Name NetCfgInstanceId -ErrorAction SilentlyContinue).NetCfgInstanceId -eq $a.InterfaceGuid } | Select-Object -First 1
        if ($k) {
            $off = (([int](Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue).PnPCapabilities) -band 0x18) -eq 0x18
            & $add "Économie d'énergie de « $($a.Name) »" $(if ($off) { 'désactivée (la carte reste allumée)' } else { 'Windows peut éteindre la carte' }) $(if ($off) { 'ok' } else { 'warn' })
        }
    }
    $udp = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services\Client' -ErrorAction SilentlyContinue).fClientDisableUDP -eq 1
    & $add 'Transport du Bureau à distance' $(if ($udp) { 'TCP seul (UDP désactivé)' } else { 'UDP et TCP (par défaut)' }) 'info'
    $pc = (& powercfg.exe /query SCHEME_CURRENT SUB_SLEEP STANDBYIDLE 2>$null) -join "`n"
    $vals = @([regex]::Matches($pc, ':\s*0x([0-9a-fA-F]{8})\s*$', 'Multiline') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
    if ($vals.Count -ge 2) {
        $ac = $vals[$vals.Count - 2]; $dc = $vals[$vals.Count - 1]
        & $add 'Mise en veille' "sur secteur : $(if ($ac) { Format-Duration ($ac / 60) } else { 'jamais' }) · sur batterie : $(if ($dc) { Format-Duration ($dc / 60) } else { 'jamais' })" $(if ($ac -and $ac -lt 3600) { 'warn' } else { 'ok' })
    }
    [pscustomobject]@{ Rows = @($rows); WifiSignal = $wifiSig; UdpOff = $udp; NetPowerOn = [bool](@($rows | Where-Object { $_.Label -like 'Économie*' -and $_.State -eq 'warn' }).Count) }
}

function Invoke-RdpClientAnalysis($Ev, [int]$Days, $Snap, $Change) {
    $rdp = @($Ev | Where-Object { $_.Log -like '*RDPClient*' } | Sort-Object Time)
    $wifiOff = @($Ev | Where-Object { $_.Log -like '*WLAN*' -and $_.Id -eq 8003 })
    $netOff = @($Ev | Where-Object { $_.Log -like '*NetworkProfile*' -and $_.Id -eq 10001 })
    $sleep = @($Ev | Where-Object { $_.Provider -like '*Kernel-Power' -and $_.Id -eq 42 })
    $wake = @($Ev | Where-Object { $_.Provider -like '*Kernel-Power' -and $_.Id -eq 107 })
    # Événements système qui reviennent sans cesse (plus de 3 par jour en moyenne) : bruit de fond, pas une cause.
    $sysAll = @($Ev | Where-Object { $_.Log -eq 'System' -and $_.Level -in 1, 2, 3 })
    $noisy = @{}; foreach ($grp in $sysAll | Group-Object { "$($_.Provider)/$($_.Id)" }) { if ($grp.Count -gt 3 * [math]::Max(1, $Days)) { $noisy[$grp.Name] = 1 } }
    $sysErr = @($sysAll | Where-Object { -not $noisy["$($_.Provider)/$($_.Id)"] })
    $recs = New-Object System.Collections.ArrayList
    $server = $null; $connAt = $null; $last = $null; $connDays = @{}   # pas $days : PowerShell ignore la casse ($Days)
    foreach ($e in $rdp) {
        switch ($e.Id) {
            1024 { $server = "$($e.Data['Value'])" }
            1025 {
                # « Déconnexions » écrites pendant l'établissement de la connexion (codes 2055, 263…), suivies d'une
                # connexion réussie dans les 2 min : étapes normales (authentification, passerelle), pas des échecs.
                foreach ($p in @($recs | Where-Object { $_.Type -eq 'Échec' -and ($e.Time - $_.End).TotalSeconds -le 120 })) { $p.Type = 'Étape'; $p.Category = 'Etape' }
                $prevOk = $last | Where-Object { $_ -and $_.Type -eq 'Déconnexion' }
                if ($prevOk -and $prevOk.Server -eq $server -and $null -eq $prevOk.Reco -and ($e.Time - $prevOk.End).TotalMinutes -le 5) { $prevOk.Reco = ($e.Time - $prevOk.End).TotalSeconds }
                $connAt = $e.Time; $connDays[$e.Time.Date] = 1
            }
            1026 {
                $v = [long]-1; [void][long]::TryParse("$($e.Data['Value'])", [ref]$v)
                $r = [pscustomobject]@{ Server = $server; Session = ''; Start = $connAt; End = $e.Time; Address = $server; Type = $(if ($connAt) { 'Déconnexion' } else { 'Échec' })
                                        Code = $(if ($v -ge 0) { $v }); ByText = $null; Reco = $null; LogoffAfter = $null; Category = $null; Core = @(); Sys = @(); Gw = @(); Simul = @(); Context = @() }
                [void]$recs.Add($r); if ($r.Type -eq 'Déconnexion') { $last = $r }; $connAt = $null
            }
        }
    }
    foreach ($r in @($recs | Where-Object { $_.Category -ne 'Etape' })) {
        $near = { param($list, $before, $after) @($list | Where-Object { ($_.Time - $r.End).TotalSeconds -ge - $before -and ($_.Time - $r.End).TotalSeconds -le $after }) }
        $r.Core = @(& $near @($rdp | Where-Object { $_.Id -in 1105, 1107, 226 }) 60 10 | ForEach-Object { $t = "$($_.Message)"; if ($t.Length -gt 200) { $t = $t.Substring(0, 200) + '…' }; "client $($_.Id) : $t" } | Select-Object -Unique)
        $r.Sys = @(& $near $sysErr 120 30 | ForEach-Object { [pscustomobject]@{ Key = "$($_.Provider)/$($_.Id)"; Text = "$($_.Provider) $($_.Id) : $(if ($_.Message.Length -gt 160) { $_.Message.Substring(0, 160) + '…' } else { $_.Message })" } })
        # @() : sous PowerShell 5.1, un résultat unique n'a pas de .Count (une seule sortie de veille passait inaperçue).
        $wk = @(& $near $wake 180 120); $sl = @(& $near $sleep 60 5)
        $wf = @(& $near $wifiOff 120 30); $nt = @(& $near $netOff 120 30)
        $ctx = @()
        if ($wk.Count -or $sl.Count) { $ctx += "PC sorti de veille à $('{0:HH:mm:ss}' -f $(if ($wk.Count) { $wk[0].Time } else { $sl[0].Time }))" }
        foreach ($x in $wf) { $ctx += "Wi-Fi « $($x.Data['SSID']) » déconnecté à $('{0:HH:mm:ss}' -f $x.Time)$(if ($x.Data['Reason']) { " ($($x.Data['Reason']))" })" }
        foreach ($x in $nt) { $ctx += "réseau « $($x.Data['Name']) » perdu à $('{0:HH:mm:ss}' -f $x.Time)" }
        $r.Context = $ctx
        $code = $r.Code
        $r.Category = if ($code -eq 1) { 'Utilisateur' }
            elseif ($code -in 2, 3) { 'ServeurFin' }
            elseif ($r.Type -eq 'Échec') { 'Echec' }
            elseif ($wk.Count -or $sl.Count) { 'Veille' }
            elseif ($wf.Count) { 'WiFi' }
            elseif ($nt.Count) { 'ReseauPerdu' }
            elseif ($code -in $RdpNetCodes -or ($null -ne $r.Reco -and $r.Reco -le 300)) { 'Reseau' }
            else { 'Inconnu' }
        $r.ByText = if ($null -ne $code -and $code -le 65535 -and $RdpClientCodes.ContainsKey([int]$code)) { "$($RdpClientCodes[[int]$code]) (code $code)" } elseif ($null -ne $code) { "code $code, non documenté par Microsoft" } else { 'aucune raison enregistrée' }
    }

    foreach ($r in @($recs | Where-Object Category -eq 'Etape')) { $r.ByText = "$(if ($null -ne $r.Code -and $r.Code -le 65535 -and $RdpClientCodes.ContainsKey([int]$r.Code)) { $RdpClientCodes[[int]$r.Code] } else { "code $($r.Code)" }), puis connexion réussie" }
    $anom = @($recs | Where-Object { $_.Category -notin 'Utilisateur', 'Etape' })
    $findings = New-Object System.Collections.ArrayList
    $addF = { param($Cat, $Level, $Count, $Cause, $Raison, $Solution) [void]$findings.Add([pscustomobject]@{ Category = $Cat; Level = $Level; Count = $Count; Cause = $Cause; Raison = $Raison; Solution = $Solution }) }
    $g = @{}; foreach ($r in $anom) { if (-not $g[$r.Category]) { $g[$r.Category] = New-Object System.Collections.ArrayList }; [void]$g[$r.Category].Add($r) }
    $lastT = { param($l) '{0:dd/MM à HH:mm}' -f ($l | Sort-Object End -Descending | Select-Object -First 1).End }
    $servers = @($recs | ForEach-Object Server | Where-Object { $_ } | Sort-Object -Unique)
    $viaGw = @($rdp | Where-Object { $_.Id -eq 1107 -and $_.Message -match 'Gateway' }).Count -gt 0

    if ($g['Veille']) { & $addF 'Veille' 'err' $g['Veille'].Count 'Mise en veille du PC pendant la session' "La connexion est tombée quand le PC s'est mis en veille ($($g['Veille'].Count) fois, dernière le $(& $lastT $g['Veille']))." 'Empêcher la mise en veille pendant le travail : Options d''alimentation, « Mettre l''ordinateur en veille » sur secteur à Jamais ou à une longue durée ; sur un portable, vérifier l''action de la fermeture du capot.' }
    if ($g['WiFi']) {
        $ss = @($g['WiFi'] | ForEach-Object { $_.Context } | ForEach-Object { if ($_ -match '^Wi-Fi « (.+?) »') { $Matches[1] } } | Sort-Object -Unique)
        & $addF 'WiFi' 'err' $g['WiFi'].Count 'Wi-Fi déconnecté pendant la session' "Le Wi-Fi$(if ($ss.Count) { " ($($ss -join ', '))" }) s'est déconnecté au moment de la coupure ($($g['WiFi'].Count) fois, dernière le $(& $lastT $g['WiFi']))$(if ($Snap.WifiSignal) { " ; signal actuel $($Snap.WifiSignal) %" })." "Brancher le PC en câble si possible, sinon le rapprocher de la borne. $(if ($Snap.NetPowerOn) { 'Empêcher Windows d''éteindre la carte (XPhare › Diagnostic › correction « Ne plus éteindre la carte »). ' })Mettre à jour le pilote Wi-Fi ; la raison de chaque déconnexion figure dans la chronologie."
    }
    if ($g['ReseauPerdu']) {
        $nn = @($g['ReseauPerdu'] | ForEach-Object { $_.Context } | ForEach-Object { if ($_ -match '^réseau « (.+?) »') { $Matches[1] } } | Group-Object | Sort-Object Count -Descending | ForEach-Object { "« $($_.Name) » ($($_.Count) fois)" })
        & $addF 'ReseauPerdu' 'err' $g['ReseauPerdu'].Count 'Réseau ou VPN perdu sur le PC au moment de la coupure' "Windows a perdu un réseau au moment de la coupure : $($nn -join ', ')." 'Si c''est le VPN : consulter le journal du client VPN à ces heures (délai d''inactivité, renégociation, reconnexion) et vérifier sa configuration. Si c''est le réseau local : câble, station d''accueil, box.'
    }
    if ($g['Reseau']) {
        $rc = @($g['Reseau'] | Where-Object { $null -ne $_.Reco -and $_.Reco -le 300 } | ForEach-Object Reco)
        & $addF 'Reseau' 'err' $g['Reseau'].Count 'Liaison perdue au-delà du PC' "$($g['Reseau'].Count) coupure(s) sans veille, sans perte du Wi-Fi ni d'un réseau sur le PC$(if ($rc.Count) { ", reconnectées en général $(Format-Duration ((Get-Median $rc) / 60)) après" }) : la liaison a lâché plus loin (box, Internet, VPN, pare-feu ou serveur)." "Lancer la Surveillance du réseau de XPhare avec $(if ($servers.Count) { $servers[0] } else { 'le serveur' }) comme cible pendant que l'utilisateur travaille : elle montre si c'est la box, Internet ou le serveur qui ne répond plus. Comparer les heures de la chronologie avec les journaux du VPN et du pare-feu$(if ($viaGw) { ' et de la passerelle Bureau à distance' }), et lancer ce script côté serveur."
    }
    if ($g['ServeurFin']) { & $addF 'ServeurFin' 'warn' $g['ServeurFin'].Count 'Session coupée par le serveur' "Le serveur a mis fin à la connexion ($($g['ServeurFin'].Count) fois, dernière le $(& $lastT $g['ServeurFin']))." 'Lancer ce script sur le serveur Bureau à distance : il donne la raison exacte (délai d''inactivité, autre connexion du même compte, administrateur).' }
    if ($g['Echec']) {
        $h = if ($servers.Count) { ($servers[0] -split ':')[0] }
        $reach = if ($h) { if (Test-TcpPort $h 443 2500) { "$h répond maintenant sur le port 443" } elseif (Test-TcpPort $h 3389 2500) { "$h répond maintenant sur le port 3389" } else { "$h ne répond pas maintenant (ports 443 et 3389)" } }
        & $addF 'Echec' 'err' $g['Echec'].Count 'Connexions impossibles' "$((@($g['Echec'] | ForEach-Object ByText) | Group-Object | ForEach-Object { "$($_.Count) × $($_.Name)" }) -join ' ; ')$(if ($reach) { " · test : $reach" })." 'Vérifier que le VPN est connecté avant de lancer le Bureau à distance, que le nom du serveur est correct et qu''Internet fonctionne.'
    }
    if ($g['Inconnu']) {
        $codes = @($g['Inconnu'] | Group-Object { "$($_.Code)" } | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) ($($_.Count) fois)" })
        $traces = @($g['Inconnu'] | ForEach-Object { $_.Core } | Where-Object { $_ -match '^client 1107' } | ForEach-Object { if ($_ -match "trace:'([^']+)'") { $Matches[1] } } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "« $($_.Name) » ($($_.Count) fois)" })
        & $addF 'Inconnu' 'warn' $g['Inconnu'].Count 'Déconnexions à raison non documentée' "Codes $($codes -join ', '), sans signification publiée par Microsoft, et rien sur le PC au même moment (ni veille, ni Wi-Fi, ni réseau perdu)$(if ($traces.Count) { ". Trace du client : $($traces -join ', ')" })." "La coupure ne vient pas du PC lui-même : la chercher sur le chemin (VPN, pare-feu$(if ($viaGw) { ', passerelle Bureau à distance' }), Internet) et côté serveur, en comparant les heures de la chronologie avec leurs journaux."
    }
    # Transport UDP instable : connexions multitransport coupées ou impossibles.
    $mtCut = @($rdp | Where-Object Id -eq 1105).Count; $mtFail = @($rdp | Where-Object Id -eq 1104).Count; $mtTry = @($rdp | Where-Object Id -eq 1102).Count
    if (-not $Snap.UdpOff -and $mtTry -ge 3 -and $mtFail -ge $mtTry * 0.3) {
        & $addF 'Udp' 'warn' $mtFail 'Transport UDP du Bureau à distance instable' "Sur $mtTry essais de transport UDP, $mtFail ont échoué : le chemin vers le serveur gère mal l'UDP (VPN, pare-feu, Wi-Fi)." 'Forcer le Bureau à distance en TCP sur ce PC (XPhare › Diagnostic › correction « Bureau à distance en TCP »), puis relancer cette analyse quelques jours plus tard avec -Depuis pour mesurer l''effet.'
    }

    # Effet d'un changement (-Depuis) : coupures anormales par jour de connexion, avant et après.
    if ($Change) {
        $c = [datetime]$Change
        $bd = @($connDays.Keys | Where-Object { $_ -lt $c.Date }).Count; $ad = @($connDays.Keys | Where-Object { $_ -gt $c.Date }).Count
        $bc = @($anom | Where-Object { $_.End.Date -lt $c.Date }).Count; $ac = @($anom | Where-Object { $_.End.Date -gt $c.Date }).Count
        $when = '{0:dd/MM/yyyy à HH:mm}' -f $c
        if ($bd -lt 2 -or $ad -lt 2) { & $addF 'Effet' 'info' $ac "Effet du changement du $when : trop tôt pour juger" "$bd jour(s) de connexion avant, $ad après : il en faut au moins 2 de chaque côté (le jour du changement n'est pas compté)." 'Relancer l''analyse après quelques jours de travail.' }
        else {
            $b = $bc / $bd; $a2 = $ac / $ad; $drop = if ($b) { 1 - $a2 / $b } else { 0 }
            $lvl = if ($drop -ge 0.5) { 'ok' } elseif ($drop -ge 0.2) { 'warn' } else { 'err' }
            $title = if ($drop -ge 0.5) { 'Amélioration nette' } elseif ($drop -ge 0.2) { 'Amélioration partielle' } else { 'Pas d''amélioration' }
            $pct = if ($b) { ' ({0:+0;-0;0} %)' -f (-100 * $drop) } else { '' }
            & $addF 'Effet' $lvl $ac "$title depuis le $when$pct" ('{0:0.#} déconnexion(s) anormale(s) par jour avant ({1} sur {2} jour(s)), {3:0.#} après ({4} sur {5} jour(s)).' -f $b, $bc, $bd, $a2, $ac, $ad) $(if ($drop -ge 0.5) { 'Le changement fonctionne : le garder.' } else { 'Garder le changement s''il ne gêne pas, et poursuivre les autres pistes.' })
        }
    }

    $order = @{ err = 0; warn = 1; info = 2; ok = 3 }
    [pscustomobject]@{
        Mode = 'Poste'; User = "$env:USERDOMAIN\$env:USERNAME"; Key = "$env:COMPUTERNAME"; Days = $Days; Servers = $servers
        Records = @($recs | Sort-Object End); Anomalies = $anom; Logons = @($rdp | Where-Object Id -eq 1025).Count; ViaGateway = $viaGw
        Findings = @($findings | Sort-Object { if ($_.Category -eq 'Effet') { 0 } else { 1 } }, { $order[$_.Level] }, { - $_.Count }); Snapshot = $Snap
    }
}

function Export-RdpClientReport($A, [string]$Dir, $Missing) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $file = Join-Path $Dir ('Analyse_RDP_poste_{0}_{1:yyyyMMdd_HHmm}.html' -f ($A.Key -replace '[^\w.-]', '_'), (Get-Date))
    $badge = @{ err = 'ERREUR'; warn = 'À VÉRIFIER'; info = 'INFO'; ok = 'OK' }
    $sb = New-Object Text.StringBuilder
    $w = { param($s) [void]$sb.AppendLine($s) }
    & $w @"
<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Analyse RDP · $(Enc $A.Key)</title>
<style>
$ReportCss
</style></head><body><main>
<header><div><div class="brand">XPhare<i>&#9632;</i></div><h1>Bureau à distance depuis ce poste · $(Enc $A.Key)</h1></div>
<div class="meta">Compte : $(Enc $A.User)<br>Serveur(s) : $(Enc ($A.Servers -join ', '))$(if ($A.ViaGateway) { ' (via passerelle)' })<br>Période : $($A.Days) jours · généré le $('{0:dd/MM/yyyy à HH:mm}' -f (Get-Date))</div></header>
"@
    $recs = @($A.Records); $anom = @($A.Anomalies)
    & $w '<h2><b>01</b>Verdict</h2>'
    if (-not $recs.Count) { & $w '<div class="card warn"><h3>Aucune connexion Bureau à distance<span class="tag">À VÉRIFIER</span></h3><p>Aucune déconnexion enregistrée par le client Windows sur la période. Le client utilisé n''est peut-être pas celui de Windows (application « Bureau à distance » du Store, client du VPN, navigateur).</p></div>' }
    elseif (-not $A.Findings.Count) { & $w "<div class=""card ok""><h3>Aucune déconnexion anormale<span class=""tag"">OK</span></h3><p>Les $($recs.Count) déconnexion(s) de la période ont été demandées sur ce PC.</p></div>" }
    foreach ($f in $A.Findings) { & $w "<div class=""card $($f.Level)""><h3>$(Enc $f.Cause)$(if ($f.Count -gt 0) { " · $($f.Count) fois" })<span class=""tag"">$($badge[$f.Level])</span></h3><p><b>Raison</b> $(Enc $f.Raison)</p><p><b>Solution</b> $(Enc $f.Solution)</p></div>" }

    & $w '<h2><b>02</b>En chiffres</h2><div class="stats">'
    & $w "<div class=""stat""><div>$($A.Logons)</div><span>connexions et reconnexions</span></div>"
    & $w "<div class=""stat""><div>$($anom.Count)</div><span>déconnexions anormales</span></div>"
    & $w "<div class=""stat""><div>$(@($recs | Where-Object { $null -ne $_.Reco -and $_.Reco -le 300 }).Count)</div><span>reconnexions automatiques</span></div>"
    & $w "<div class=""stat""><div>$(@($recs | Where-Object { @($_.Context).Count }).Count)</div><span>avec un événement du PC au même moment</span></div></div>"
    if ($anom.Count) {
        $byDay = @{}; foreach ($r in $anom) { $byDay[$r.End.Date] = 1 + [int]$byDay[$r.End.Date] }
        $max = [math]::Max(1, ($byDay.Values | Measure-Object -Maximum).Maximum)
        & $w '<p class="note">Déconnexions anormales par jour</p><div class="bars">'
        for ($d = (Get-Date).Date.AddDays(-$A.Days); $d -le (Get-Date).Date; $d = $d.AddDays(1)) { $v = [int]$byDay[$d]; & $w "<div class=""bar"" title=""$('{0:dddd dd/MM}' -f $d) : $v""><span>$(if ($v) { $v })</span><i class=""$(if (-not $v) { 'z' })"" style=""height:$([math]::Max(2, [int](80 * $v / $max)))px""></i><span>$('{0:dd/MM}' -f $d)</span></div>" }
        & $w '</div>'
    }

    & $w '<h2><b>03</b>Chronologie</h2>'
    if ($recs.Count) {
        & $w '<div class="tw"><table><tr><th>Fin</th><th>Serveur</th><th>Connectée depuis</th><th>Cause</th><th>Raison (client Windows)</th><th>Ensuite</th><th>Sur le PC au même moment</th></tr>'
        foreach ($r in ($recs | Where-Object Category -ne 'Etape' | Sort-Object End -Descending)) {
            $lvl = $ClientCategories[$r.Category].Level
            $same = @(@(@($r.Context) + @($r.Core | Select-Object -First 2) + @($r.Sys | ForEach-Object Text | Select-Object -First 2)) | Where-Object { $_ })
            & $w ("<tr class=""$lvl""><td class=""nowrap"">$('{0:ddd dd/MM HH:mm:ss}' -f $r.End)</td><td>$(Enc $r.Server)</td>" +
                  "<td class=""nowrap"">$(if ($r.Start) { "$(Format-Duration ($r.End - $r.Start).TotalMinutes)<small>$('{0:dd/MM HH:mm}' -f $r.Start)</small>" } else { '<small>non connectée</small>' })</td>" +
                  "<td>$(Enc $ClientCategories[$r.Category].Title)</td><td>$(Enc $r.ByText)</td><td>$(if ($null -ne $r.Reco) { "reconnectée après $(Format-Duration ($r.Reco / 60))" })</td>" +
                  "<td>$(if ($same.Count) { '<small>' + (($same | ForEach-Object { Enc $_ }) -join '<br>') + '</small>' })</td></tr>")
        }
        & $w '</table></div>'
    }

    & $w '<h2><b>04</b>État actuel du poste</h2><div class="tw"><table><tr><th>Élément</th><th>État</th></tr>'
    foreach ($s in $A.Snapshot.Rows) { & $w "<tr class=""$(if ($s.State -in 'warn', 'err') { $s.State })""><td>$(Enc $s.Label)</td><td>$(Enc $s.Value)</td></tr>" }
    & $w '</table></div>'

    & $w '<h2><b>05</b>Méthode et limites</h2><ul class="note">'
    & $w '<li>Sources : journal du client Bureau à distance de Windows (connexion 1024 et 1025, déconnexion 1026 avec sa raison, transport UDP 1102 à 1105, traces 1107), Wi-Fi (8001, 8003), réseaux (10001), veille (Kernel-Power 42, 107) et Système, lus en lecture seule.</li>'
    & $w '<li>Un événement du PC (veille, Wi-Fi, réseau perdu) entre 2 min avant et 30 s après une déconnexion en est retenu comme la cause.</li>'
    & $w '<li>Seules les connexions faites avec le client Windows (mstsc, fichiers .rdp) sont enregistrées ; l''application « Bureau à distance » du Store ou un client web n''y figurent pas.</li>'
    & $w '<li>Pour la raison côté serveur, lancer ce même script sur le serveur Bureau à distance.</li>'
    foreach ($m in @($Missing)) { & $w "<li>Non lu : $(Enc $m)</li>" }
    & $w '</ul></main></body></html>'
    [IO.File]::WriteAllText($file, $sb.ToString(), (New-Object Text.UTF8Encoding $true))
    $file
}

# Test d'un port TCP avec délai court (passerelle 443, Bureau à distance 3389).
function Test-TcpPort([string]$HostName, [int]$Port, [int]$TimeoutMs = 2000) {
    $c = New-Object Net.Sockets.TcpClient
    try { $ar = $c.BeginConnect($HostName, $Port, $null, $null); ($ar.AsyncWaitHandle.WaitOne($TimeoutMs) -and $c.Connected) } catch { $false } finally { $c.Close() }
}
#endregion

#region Lancement
if ($MyInvocation.InvocationName -ne '.') {
    $Serveurs = @($Serveurs | ForEach-Object { "$_" -split '[,;\s]+' } | Where-Object { $_ })
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $chg = $null
    if ($Depuis) {
        try { $chg = [datetime]::Parse($Depuis, [Globalization.CultureInfo]'fr-FR') }
        catch { Write-Host "  Date -Depuis illisible ($Depuis) : format attendu 05/11/2026 09:15" -ForegroundColor DarkYellow }
    }

    # Poste de travail (ou -Poste) : analyse des connexions de ce PC vers un serveur, sans droits administrateur.
    $workstation = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).ProductType -eq 1
    if ($Poste -or ($workstation -and -not $Serveurs.Count)) {
        $Host.UI.RawUI.WindowTitle = 'XPhare · Analyse du Bureau à distance de ce poste'
        Write-Host ''
        Write-Host '  XPhare ■ Bureau à distance depuis ce poste' -ForegroundColor Red
        Write-Host "  $env:COMPUTERNAME · période : $Jours jours · lecture seule" -ForegroundColor Gray
        Write-Host ''
        $cd = Read-ClientData $Jours
        $snap = Get-ClientSnapshot
        $analysis = Invoke-RdpClientAnalysis $cd.Events $Jours $snap $chg
        Write-RdsSummary $analysis
        # Rapport non écrit (dossier plein ou protégé) : le résumé ci-dessus reste lisible, l'erreur est dite clairement.
        $report = try { Export-RdpClientReport $analysis $RdsReportDir $cd.Missing } catch { Write-Host "  Rapport non écrit dans $RdsReportDir : $($_.Exception.Message)" -ForegroundColor Red; return }
        Write-Host ''
        Write-Host "  Rapport : $report" -ForegroundColor Green
        if (-not $SansOuvrir) { try { Start-Process $report } catch {} }
        return
    }

    if (-not $isAdmin) {
        Write-Host 'Les journaux des sessions ne sont lisibles qu''en administrateur : relance en administrateur…' -ForegroundColor Yellow
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', "`"$PSCommandPath`"", '-Jours', $Jours)
        if ($Utilisateur) { $a += '-Utilisateur', "`"$Utilisateur`"" }
        if ($Serveurs.Count) { $a += '-Serveurs', ($Serveurs -join ',') }
        if ($Depuis) { $a += '-Depuis', "`"$Depuis`"" }
        if ($SansOuvrir) { $a += '-SansOuvrir' }
        try { Start-Process powershell.exe -Verb RunAs -ArgumentList $a -ErrorAction Stop; return }
        catch { Write-Host 'Élévation refusée : analyse limitée à ce qui est lisible sans droits administrateur.' -ForegroundColor DarkYellow }
    }
    $Host.UI.RawUI.WindowTitle = 'XPhare · Analyse des déconnexions RDS'
    Write-Host ''
    Write-Host '  XPhare ■ Analyse des déconnexions Bureau à distance' -ForegroundColor Red
    Write-Host "  Période : $Jours jours · lecture seule" -ForegroundColor Gray
    Write-Host ''
    $collections = @(Get-RdsCollections)
    if (-not $Serveurs.Count) {
        $Serveurs = @($env:COMPUTERNAME) + @($collections | ForEach-Object { $_.Hosts } | ForEach-Object { "$_".Split('.')[0] } | Where-Object { $_ -and $_ -ne $env:COMPUTERNAME } | Sort-Object -Unique)
        if ($Serveurs.Count -gt 1) { Write-Host "  Hôtes de session des collections : $($Serveurs -join ', ')" -ForegroundColor Gray }
    }
    $data = @(Read-Servers $Serveurs $Jours)
    if (-not $data.Count) { Write-Host '  Aucun serveur lu.' -ForegroundColor Red; return }
    if (-not $Utilisateur) {
        $seen = @(Get-SeenUsers $data)
        if (-not $seen.Count) { Write-Host "  Aucune session Bureau à distance sur ces $Jours jours." -ForegroundColor Yellow; return }
        Write-Host ''
        Write-Host '  Utilisateurs vus sur la période (classés par nombre de déconnexions) :' -ForegroundColor White
        $i = 0
        foreach ($u in $seen | Select-Object -First 40) { $i++; Write-Host ('  {0,3}. {1,-32} {2,4} déconnexion(s)  {3,4} connexion(s)  dernière : {4:dd/MM HH:mm}' -f $i, $u.Name, $u.Disconnects, $u.Logons, $u.Last) }
        Write-Host ''
        $ans = Read-Host '  Numéro ou nom du compte à analyser'
        if (-not $ans) { return }
        $Utilisateur = if ($ans -match '^\d+$' -and [int]$ans -ge 1 -and [int]$ans -le [math]::Min(40, $seen.Count)) { $seen[[int]$ans - 1].Name } else { $ans.Trim() }
    }
    $ad = Get-AdTsLimits (ConvertTo-UserKey $Utilisateur)
    $analysis = Invoke-RdsAnalysis $data $Utilisateur $Jours $collections $ad $chg
    Write-RdsSummary $analysis
    $report = try { Export-RdsReport $analysis $RdsReportDir } catch { Write-Host "  Rapport non écrit dans $RdsReportDir : $($_.Exception.Message)" -ForegroundColor Red; return }
    Write-Host ''
    Write-Host "  Rapport : $report" -ForegroundColor Green
    if (-not $SansOuvrir) { try { Start-Process $report } catch {} }
}
#endregion
}

# Script d'analyse écrit à côté des fichiers temporaires du compte (relancé en administrateur par lui-même si besoin).
function Save-RdsAnalysisScript {
    $path = Join-Path ([IO.Path]::GetTempPath()) $RdsScriptName
    [IO.File]::WriteAllText($path, $RdsAnalysisScript.ToString().Trim(), (New-Object Text.UTF8Encoding $true))
    $path
}

function Start-RdsAnalysis {
    try { $path = Save-RdsAnalysisScript }
    catch { Write-Log "Analyse Bureau à distance : script non écrit ($($_.Exception.Message))" 'ERROR'; Show-Toast 'Analyse Bureau à distance impossible (voir le journal)' 'err'; return }
    if ((Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).ProductType -ne 1) {
        Write-Log "Analyse des coupures Bureau à distance du serveur : fenêtre ouverte pour choisir le compte ($path)"
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$path`""
        Show-Toast 'Analyse RDS ouverte dans une fenêtre : choisir le compte à analyser' 'info'
        return
    }
    Invoke-QueuedAction $RdsTileName {
        param($d)
        $r = Invoke-RdsPosteAnalysis $d.Path
        $rep = Get-ChildItem -LiteralPath $RdsReportDir -Filter '*.html' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($rep -and -not $SelfTest) { Start-Process $rep.FullName }
        $r
    } @{ Path = $path } '*'
}
#endregion
