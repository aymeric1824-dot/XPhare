#region Diagnostic : services (postes et serveurs)
# Services de Windows indispensables, avec leur démarrage par défaut (remis par la correction ServiceEnable).
# Level : gravité s'il est désactivé ; Server / Client : seulement sur ce type de machine ; Domain : seulement dans un
# domaine ; ModeDc : démarrage par défaut sur un contrôleur de domaine. Les services déjà vus par un autre thème
# (Windows Update, BITS, chiffrement, impression, son, recherche) n'y sont pas, pour ne pas les signaler deux fois.
function Get-EssentialServices {
    @(
        @{ Name = 'RpcSs'; Mode = 'Automatic'; Level = 'err'; Why = 'base de Windows : presque tout en dépend' }
        @{ Name = 'DcomLaunch'; Mode = 'Automatic'; Level = 'err'; Why = 'base de Windows' }
        @{ Name = 'RpcEptMapper'; Mode = 'Automatic'; Level = 'err'; Why = 'base de Windows' }
        @{ Name = 'EventLog'; Mode = 'Automatic'; Level = 'err'; Why = 'journaux d''événements' }
        @{ Name = 'Winmgmt'; Mode = 'Automatic'; Level = 'err'; Why = 'WMI : inventaire, scripts, logiciels de gestion et antivirus' }
        @{ Name = 'Schedule'; Mode = 'Automatic'; Level = 'err'; Why = 'tâches planifiées (mises à jour, sauvegardes)' }
        @{ Name = 'SamSs'; Mode = 'Automatic'; Level = 'err'; Why = 'comptes et sécurité' }
        @{ Name = 'ProfSvc'; Mode = 'Automatic'; Level = 'err'; Why = 'ouverture de session' }
        @{ Name = 'Power'; Mode = 'Automatic'; Level = 'warn'; Why = 'alimentation' }
        @{ Name = 'PlugPlay'; Mode = 'Manual'; Level = 'err'; Why = 'détection des périphériques' }
        @{ Name = 'Dnscache'; Mode = 'Automatic'; Level = 'err'; Why = 'résolution des noms (Internet, domaine)' }
        @{ Name = 'Dhcp'; Mode = 'Automatic'; Level = 'err'; Why = 'adresse IP automatique' }
        @{ Name = 'nsi'; Mode = 'Automatic'; Level = 'err'; Why = 'réseau' }
        @{ Name = 'NlaSvc'; Mode = 'Automatic'; Level = 'warn'; Why = 'détection du réseau (profil, accès Internet)' }
        @{ Name = 'LanmanWorkstation'; Mode = 'Automatic'; Level = 'err'; Why = 'accès aux partages et lecteurs réseau' }
        @{ Name = 'LanmanServer'; Mode = 'Automatic'; Level = 'err'; Server = $true; Why = 'partages du serveur (dont SYSVOL et NETLOGON sur un contrôleur)' }
        @{ Name = 'mpssvc'; Mode = 'Automatic'; Level = 'err'; Why = 'pare-feu Windows' }
        @{ Name = 'BFE'; Mode = 'Automatic'; Level = 'err'; Why = 'pare-feu, IPsec et VPN' }
        @{ Name = 'gpsvc'; Mode = 'Automatic'; Level = 'err'; Domain = $true; Why = 'stratégies de groupe' }
        @{ Name = 'Netlogon'; Mode = 'Automatic'; Level = 'err'; Domain = $true; Why = 'connexion au domaine' }
        @{ Name = 'W32Time'; Mode = 'Manual'; ModeDc = 'Automatic'; Level = 'warn'; Domain = $true; Why = 'heure du domaine (Kerberos refuse un écart de plus de 5 minutes)' }
        @{ Name = 'TrustedInstaller'; Mode = 'Manual'; Level = 'warn'; Why = 'installation des mises à jour et des fonctionnalités' }
        @{ Name = 'msiserver'; Mode = 'Manual'; Level = 'warn'; Why = 'installation des logiciels (.msi)' }
        @{ Name = 'wscsvc'; Mode = 'Automatic'; Level = 'warn'; Client = $true; Why = 'Centre de sécurité : état de l''antivirus et du pare-feu' }
        @{ Name = 'Wcmsvc'; Mode = 'Automatic'; Level = 'warn'; Client = $true; Why = 'connexions réseau (Wi-Fi, câble)' }
    )
}

# Services en démarrage automatique qui s'arrêtent seuls normalement (mise à jour lancée puis terminée, licence…).
function Test-ServiceStopNormal([string]$Name) {
    $Name -match '^(gupdatem?|edgeupdatem?|GoogleUpdater.*|MicrosoftEdgeElevationService|sppsvc|RemoteRegistry|MapsBroker|tiledatamodelsvc|WbioSrvc|DoSvc|wuauserv|UsoSvc|BITS|CDPSvc|clr_optimization_.*|ShellHWDetection|TabletInputService|WMPNetworkSvc|AdobeARMservice|MozillaMaintenance|ClickToRunSvc)$'
}

# Programme d'un service d'après sa ligne de commande (PathName) : guillemets, variables, chemins NT (\SystemRoot\, \??\).
function Get-ServiceExePath([string]$PathName, [string]$WinDir = $env:windir) {
    $p = "$PathName".Trim()
    if (-not $p) { return '' }
    $exe = if ($p -match '^"([^"]+)"') { $Matches[1] } elseif ($p -match '^(.+?\.(exe|com|bat|cmd))(\s|$)') { $Matches[1] } else { ($p -split '\s+')[0] }
    $exe = [Environment]::ExpandEnvironmentVariables($exe) -replace '^\\\?\?\\', ''
    if ($exe -match '^\\SystemRoot\\(.*)$') { $exe = Join-Path $WinDir $Matches[1] }
    elseif ($exe -match '^(?i)system32\\') { $exe = Join-Path $WinDir $exe }
    $exe
}

# Problèmes des services. $Ctx : IsServer, IsDomain, JustBooted, Triggered (noms lancés sur événement), WinDir,
# Exists (bloc : le fichier existe ?), Crashes (nom → nombre d'arrêts brutaux en 7 jours), LogonFail (nom → compte refusé).
# Résultat : Kind, Name, Display, State, Text, Fix (correction de l'outil, vide sinon), Solution.
function Get-ServiceIssues($Services, [hashtable]$Ctx) {
    $winDir = if ($Ctx.WinDir) { $Ctx.WinDir } else { $env:windir }
    # Service 32 bits inscrit sous System32 : Windows lance en fait le programme de SysWOW64.
    $exists = if ($Ctx.Exists) { $Ctx.Exists } else { { param($f) (Test-Path -LiteralPath $f) -or (Test-Path -LiteralPath ($f -replace '(?i)\\system32\\', '\SysWOW64\')) } }
    $byName = @{}; foreach ($s in $Services) { $byName["$($s.Name)"] = $s }
    $issue = { param($Kind, $S, $State, $Text, $Fix, $Solution) [pscustomobject]@{ Kind = $Kind; Name = "$($S.Name)"; Display = $(if ($S.DisplayName) { "$($S.DisplayName)" } else { "$($S.Name)" }); State = $State; Text = $Text; Fix = $Fix; Solution = $Solution } }
    # Services indispensables désactivés.
    foreach ($e in Get-EssentialServices) {
        if (($e.Server -and -not $Ctx.IsServer) -or ($e.Client -and $Ctx.IsServer) -or ($e.Domain -and -not $Ctx.IsDomain)) { continue }
        $s = $byName[$e.Name]
        if ($s -and "$($s.StartMode)" -eq 'Disabled') { & $issue 'disabled' $s $e.Level "Désactivé : $($e.Why)" 'ServiceEnable' 'remettre le démarrage par défaut de Windows' }
    }
    foreach ($s in $Services) {
        $name = "$($s.Name)"; $mode = "$($s.StartMode)"
        $exe = Get-ServiceExePath "$($s.PathName)" $winDir
        $inWin = $exe -and $exe.StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase)
        $missing = $exe -and "$($s.State)" -ne 'Running' -and -not (& $exists $exe)
        if ($missing -and $mode -ne 'Disabled') {
            & $issue 'orphan' $s 'warn' "Programme introuvable ($exe) : logiciel désinstallé incomplètement" 'ServiceDisable' 'désactiver le service (réversible), ou réinstaller le logiciel s''il sert encore'
            continue
        }
        if ($Ctx.LogonFail -and $Ctx.LogonFail.ContainsKey($name) -and $mode -ne 'Disabled') {   # désactivé depuis : plus rien à signaler
            & $issue 'logon' $s 'err' "Ne démarre pas : mot de passe du compte « $($s.StartName) » refusé (changé ou expiré)" '' 'Services › ce service › Connexion : retaper le mot de passe actuel du compte, puis démarrer le service (ou passer à un compte de service géré)'
        }
        # Arrêt propre (code 0) : service qui s'arrête seul une fois son travail fait (mises à jour) ; seuls les échecs
        # comptent. 1077 : jamais démarré depuis le démarrage de Windows (normal pendant les 10 premières minutes).
        elseif ($mode -eq 'Auto' -and "$($s.State)" -ne 'Running' -and [int]$s.ExitCode -ne 0 -and -not (Test-ServiceStopNormal $name) -and
                @($Ctx.Triggered) -notcontains $name -and -not ($s.DelayedAutoStart -and $Ctx.JustBooted) -and -not ([int]$s.ExitCode -eq 1077 -and $Ctx.JustBooted)) {
            $code = if ([int]$s.ExitCode -eq 1077) { ' : il n''a pas démarré avec Windows' } else { " (code de sortie $($s.ExitCode))" }
            & $issue 'stopped' $s 'warn' "Arrêté alors qu'il démarre avec Windows$code" $(if ($inWin) { 'ServiceRestartWin' } else { 'ServiceRestart' }) 'le démarrer ; s''il s''arrête encore, réparer ou mettre à jour le logiciel qui le fournit'
        }
        if ($Ctx.Crashes -and $Ctx.Crashes[$name] -ge 3) {
            & $issue 'crash' $s 'warn' "Arrêté brutalement $($Ctx.Crashes[$name]) fois en 7 jours" $(if ($name -eq 'WSearch') { 'SearchReset' } else { '' }) 'mettre à jour ou réparer le logiciel qui le fournit (Recherche Windows : reconstruire l''index) ; Observateur d''événements › Système (événements 7031 et 7034) pour l''heure exacte'
        }
        # Chemin avec espaces sans guillemets : un programme déposé plus haut dans le chemin serait lancé à sa place.
        $raw = "$($s.PathName)".Trim()
        if ($exe -and -not $inWin -and $raw -and -not $raw.StartsWith('"') -and $exe.Contains(' ')) {
            & $issue 'unquoted' $s 'warn' "Chemin avec espaces sans guillemets : $raw" 'ServicePathQuote' 'mettre le chemin du programme entre guillemets (faille connue : un programme placé dans le chemin serait lancé à sa place)'
        }
        # Serveur : services de jeux Xbox (installés avec l'expérience Bureau), désactivation recommandée par Microsoft.
        if ($Ctx.IsServer -and $name -match '^(XblAuthManager|XblGameSave)$' -and $mode -ne 'Disabled') {
            & $issue 'useless' $s 'warn' 'Service de jeux Xbox inutile sur un serveur' 'ServiceDisableUseless' 'le désactiver (recommandation de Microsoft pour Windows Server avec l''expérience Bureau)'
        }
    }
}

# Thème « Services » : vue d'ensemble, puis une ligne par service à corriger (15 au plus par type).
function Get-DiagServices {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Arg, $Solution) Add-ServerRow $rows $Label $State $Detail $Fix $Arg $Solution }
    try { $svcs = @(Get-CimInstance Win32_Service -ErrorAction Stop) }
    catch { & $add 'Services' 'warn' "Liste illisible : $($_.Exception.Message)" 'WmiRepair' '' 'réparer WMI puis relancer l''analyse'; return , $rows.ToArray() }
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
    $base = [Microsoft.Win32.Registry]::LocalMachine
    $triggered = @(foreach ($s in $svcs) { $k = $base.OpenSubKey("SYSTEM\CurrentControlSet\Services\$($s.Name)\TriggerInfo"); if ($k) { $k.Close(); "$($s.Name)" } })
    # Événements du gestionnaire de services : nom affiché (ou nom court) en premier paramètre.
    $byDisplay = @{}; foreach ($s in $svcs) { $byDisplay["$($s.DisplayName)"] = "$($s.Name)"; $byDisplay["$($s.Name)"] = "$($s.Name)" }
    $crashes = @{}; $logon = @{}
    foreach ($ev in @(Get-DiagEvents 'System' -Provider 'Service Control Manager' -Id 7000, 7031, 7034, 7038 -Days 7)) {
        $n = $byDisplay["$(@($ev.Properties)[0].Value)"]
        if (-not $n) { continue }
        if ($ev.Id -in 7031, 7034) { $crashes[$n] = [int]$crashes[$n] + 1 }
        elseif ($ev.Id -eq 7038 -or "$($ev.Message)" -match '1069|ouverture de session|logon failure') { $logon[$n] = $true }
    }
    # Compte refusé il y a quelques jours, mais service démarré depuis : réglé.
    foreach ($n in @($logon.Keys)) { $s = @($svcs | Where-Object { "$($_.Name)" -eq $n })[0]; if ($s -and "$($s.State)" -eq 'Running') { $logon.Remove($n) } }
    $ctx = @{ IsServer = [bool]$IsServer; IsDomain = [bool]$cs.PartOfDomain
              JustBooted = [bool]($boot -and ((Get-Date) - $boot).TotalMinutes -lt 10); Triggered = $triggered; Crashes = $crashes; LogonFail = $logon }
    $issues = @(Get-ServiceIssues $svcs $ctx)
    $running = @($svcs | Where-Object { "$($_.State)" -eq 'Running' }).Count
    $disabled = @($svcs | Where-Object { "$($_.StartMode)" -eq 'Disabled' }).Count
    & $add 'Services' 'ok' "$($svcs.Count) services : $running démarrés, $disabled désactivés · $(if ($issues.Count) { "$($issues.Count) à voir ci-dessous" } else { 'aucun problème trouvé' })"
    $titles = [ordered]@{ disabled = 'Service indispensable désactivé'; logon = 'Compte du service refusé'; stopped = 'Service arrêté'; orphan = 'Service orphelin'; crash = 'Service instable'; unquoted = 'Chemin du service non protégé'; useless = 'Service inutile' }
    foreach ($kind in $titles.Keys) {
        $list = @($issues | Where-Object Kind -eq $kind)
        foreach ($i in $list | Select-Object -First 15) { & $add "$($titles[$kind]) : $($i.Display)" $i.State $i.Text $i.Fix $i.Name $i.Solution }
        if ($list.Count -gt 15) { & $add "$($titles[$kind]) : $($list.Count - 15) autre(s)" 'warn' (($list | Select-Object -Skip 15 | ForEach-Object Display) -join ', ') '' '' 'Services (services.msc)' }
    }
    , $rows.ToArray()
}

# Correction : démarrage par défaut de Windows remis (automatique ou manuel), service démarré s'il est automatique.
$ServiceEnableScript = $ServiceFindScript + "`$modes = @{ $((Get-EssentialServices | ForEach-Object { "'$($_.Name)' = '$($_.Mode)'" }) -join '; ') }`r`n" + @'
$mode = $modes[$s.Name]; if (-not $mode) { $mode = 'Manual' }
if ($s.Name -eq 'W32Time' -and (Get-Service NTDS -ErrorAction SilentlyContinue)) { $mode = 'Automatic' }
Set-Service -Name $s.Name -StartupType $mode
if ($mode -eq 'Automatic') {
    Start-Service -Name $s.Name -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    if ((Get-Service -Name $s.Name).Status -ne 'Running') { throw "Service $($s.DisplayName) réactivé mais il ne démarre pas : redémarrer l'ordinateur, puis relancer l'analyse" }
}
Write-Host "Service $($s.DisplayName) : démarrage $(if ($mode -eq 'Automatic') { 'automatique, démarré' } else { 'manuel (lancé par Windows quand il sert)' })"
'@

# Correction : chemin du programme mis entre guillemets (ImagePath, valeur à développer gardée).
$ServicePathQuoteScript = $ServiceFindScript + @'
$key = "HKLM:\SYSTEM\CurrentControlSet\Services\$($s.Name)"
$img = "$((Get-ItemProperty -LiteralPath $key -Name ImagePath -ErrorAction Stop).ImagePath)"
if ($img.TrimStart().StartsWith('"')) { Write-Host 'Chemin déjà entre guillemets'; exit 10 }
if ($img -notmatch '^\s*(.+?\.exe)(\s.*)?$') { throw "Chemin non reconnu : $img" }
$exe = $Matches[1]; $rest = $Matches[2]
if (-not (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($exe)))) { throw "Programme introuvable : $exe" }
Set-ItemProperty -LiteralPath $key -Name ImagePath -Value ('"' + $exe + '"' + $rest) -Type ExpandString
Write-Host "Chemin protégé par des guillemets. Ancienne valeur : $img"
'@
#endregion
