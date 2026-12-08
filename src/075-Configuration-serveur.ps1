#region Configuration Windows : réglages du serveur (base, rôles et fonctionnalités, services)
# Ajoutés seulement sur un serveur ($IsServer) : groupes « Serveur » (réglages de base, avec ceux du poste gardés),
# « Rôles et services » et « Active Directory » (comptes du domaine, voir 077).
$NtpPeers = '0.fr.pool.ntp.org,0x8 1.fr.pool.ntp.org,0x8 2.fr.pool.ntp.org,0x8 3.fr.pool.ntp.org,0x8'
$IeEscKey = 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\{A509B1A7-37EF-4b3f-8CFC-4F3A74704073}'
$HighPerfScheme = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$RdpKey = 'HKLM:\System\CurrentControlSet\Control\Terminal Server'

# Source d'heure selon le rôle (Win32_ComputerSystem.DomainRole) : 5 = contrôleur principal (PDC), serveur de
# référence du domaine ; 3 et 4 = membre ou autre contrôleur, heure du domaine ; 0 à 2 = hors domaine.
$TimeSourceScript = @"
`$peers = '$NtpPeers'
`$cs = Get-CimInstance Win32_ComputerSystem
`$role = [int]`$cs.DomainRole
# Seul le PDC du domaine racine de la forêt prend l'heure dehors ; le PDC d'un domaine enfant suit la hiérarchie.
if (`$role -eq 5) { try { if ([DirectoryServices.ActiveDirectory.Forest]::GetCurrentForest().RootDomain.Name -ne `$cs.Domain) { `$role = 4 } } catch { } }
Set-Service W32Time -StartupType Automatic
Start-Service W32Time -ErrorAction SilentlyContinue
if (`$role -in 3, 4) { `$a = @('/syncfromflags:domhier', '/update'); `$how = 'heure du domaine' }
else {
    `$a = @("/manualpeerlist:`$peers", '/syncfromflags:manual', '/update')
    if (`$role -eq 5) { `$a += '/reliable:yes'; `$how = 'fr.pool.ntp.org, serveur de référence du domaine (PDC)' } else { `$how = 'fr.pool.ntp.org' }
}
& w32tm.exe /config @a | Out-Null
if (`$LASTEXITCODE) { throw "w32tm a refusé le réglage (code `$LASTEXITCODE)" }
Restart-Service W32Time -Force
& w32tm.exe /resync /rediscover | Out-Null
Write-Host "Source d'heure : `$how"
"@

function Test-TimeSourceSet {
    $p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' -ErrorAction SilentlyContinue
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $role = [int]$cs.DomainRole
    if ($role -eq 5) { try { if ([DirectoryServices.ActiveDirectory.Forest]::GetCurrentForest().RootDomain.Name -ne $cs.Domain) { $role = 4 } } catch { } }
    if ($role -in 3, 4) { "$($p.Type)" -eq 'NT5DS' } else { "$($p.Type)" -eq 'NTP' -and "$($p.NtpServer)" -match 'fr\.pool\.ntp\.org' }
}

if ($IsServer) {
    $SystemGroups.Insert(1, 'Rôles et services', 'E912')
    $SystemActions['IeEsc'] = @{ Name = 'Désactiver la sécurité renforcée d''Internet Explorer'; Desc = 'Comptes administrateurs seulement · prise en compte à la prochaine ouverture de session'; Group = 'Poste'
        Script = "if (Test-Path -LiteralPath '$IeEscKey') { Set-ItemProperty -LiteralPath '$IeEscKey' -Name IsInstalled -Value 0 -Type DWord }"
        Check = { $v = (Get-ItemProperty -LiteralPath $IeEscKey -ErrorAction SilentlyContinue).IsInstalled; $null -eq $v -or $v -eq 0 } }
    $SystemActions['HighPerf'] = @{ Name = 'Mode d''alimentation Performances élevées'; Desc = 'powercfg · le processeur ne ralentit plus pour économiser'; Group = 'Poste'
        Script = "powercfg /setactive $HighPerfScheme; if (`$LASTEXITCODE) { throw 'Mode Performances élevées introuvable sur ce serveur' }"
        Check = { "$(powercfg /getactivescheme)" -match $HighPerfScheme } }
    $SystemActions['RdpNla'] = @{ Name = 'Bureau à distance avec authentification réseau (NLA)'; Desc = 'Active RDP, exige l''authentification avant l''ouverture de session, ouvre le pare-feu'; Group = 'Poste'
        Script = "Set-ItemProperty '$RdpKey' fDenyTSConnections 0; Set-ItemProperty '$RdpKey\WinStations\RDP-Tcp' UserAuthentication 1 -Type DWord; Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'"
        Check = { (Get-ItemProperty $RdpKey -ErrorAction SilentlyContinue).fDenyTSConnections -eq 0 -and (Get-ItemProperty "$RdpKey\WinStations\RDP-Tcp" -ErrorAction SilentlyContinue).UserAuthentication -eq 1 } }
    $SystemActions['TimeSource'] = @{ Name = 'Source d''heure'; Desc = 'Contrôleur principal (PDC) ou serveur hors domaine : fr.pool.ntp.org · autres serveurs du domaine : heure du domaine'; Group = 'Poste'
        Script = $TimeSourceScript; Check = { Test-TimeSourceSet } }
    $SystemActions['ServerFeatures'] = @{ Name = 'Ajouter ou retirer des rôles et fonctionnalités'; Desc = 'Liste complète de Windows Server, avec recherche · choix au clic sur LANCER · redémarrage signalé'; Group = 'Rôles et services'; Script = $null; Check = $null }
    $SystemActions['ServerServices'] = @{ Name = 'Régler le démarrage des services'; Desc = 'Changements conseillés déjà réglés, puis tous les services au choix · choix au clic sur LANCER'; Group = 'Rôles et services'; Script = $null; Check = $null }
}

# --- Rôles et fonctionnalités -------------------------------------------------------------------------------------
# Liste lue en arrière-plan (Get-WindowsFeature) : objets Name, Display, Installed, Type, Depth, State ; ou Error.
function Read-ServerFeatures {
    @(Invoke-InBackground -Script {
        try {
            Import-Module ServerManager -ErrorAction Stop
            Get-WindowsFeature -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Display = $_.DisplayName; Installed = [bool]$_.Installed; Type = "$($_.FeatureType)"; Depth = [int]$_.Depth; State = "$($_.InstallState)" } }
        }
        catch { [pscustomobject]@{ Error = $_.Exception.Message } }
    })
}

# Ligne de la liste : retrait d'un contrôleur de domaine refusé ici (rétrogradation par le Gestionnaire de serveur).
function ConvertTo-FeatureChoice($F) {
    $state = if ($F.Installed) { 'installé' } elseif ($F.State -eq 'Removed') { 'fichiers retirés de Windows : source d''installation nécessaire' } else { 'disponible' }
    $locked = $F.Installed -and $F.Name -eq 'AD-Domain-Services'
    [pscustomobject]@{ Key = $F.Name; Label = "$(if ($F.Depth -gt 1) { ('    ' * ($F.Depth - 2)) + '└ ' })$($F.Display)"
                       Detail = "$($F.Name) · $state$(if ($locked) { ' · retrait par la rétrogradation du contrôleur (Gestionnaire de serveur)' })"; Checked = [bool]$F.Installed; Enabled = -not $locked }
}

# Différence entre la liste cochée et l'état actuel : rôles à ajouter, à retirer.
function Get-FeatureChanges($Features, $Checked) {
    @{ Add = @($Features | Where-Object { -not $_.Installed -and $Checked.ContainsKey($_.Name) -and $Checked[$_.Name] } | ForEach-Object Name)
       Remove = @($Features | Where-Object { $_.Installed -and $Checked.ContainsKey($_.Name) -and -not $Checked[$_.Name] } | ForEach-Object Name) }
}

function Get-ServerFeaturesChoice {
    $StatusText.Text = 'Préparation · lecture des rôles et fonctionnalités…'
    $feats = @(Read-ServerFeatures)
    $bad = @($feats | Where-Object { $_.PSObject.Properties['Error'] })
    if ($bad.Count -or -not $feats.Count) {
        $why = if ($bad.Count) { $bad[0].Error } else { 'liste vide' }
        [void](Show-XMessage "Liste des rôles illisible : $why$(if (-not $IsAdmin) { "`n`nElle se lit avec les droits administrateur : cliquer sur « Relancer en admin », puis LANCER." })" 'XPhare · Rôles et fonctionnalités' 'OK' 'Warning')
        return $null
    }
    $groups = @(@{ Header = 'Rôles'; NoAll = $true; Choices = @($feats | Where-Object Type -ne 'Feature' | ForEach-Object { ConvertTo-FeatureChoice $_ }) }
                @{ Header = 'Fonctionnalités'; NoAll = $true; Choices = @($feats | Where-Object Type -eq 'Feature' | ForEach-Object { ConvertTo-FeatureChoice $_ }) })
    $r = Show-ChoiceDialog 'Rôles et fonctionnalités' 'Cochée = installée. Cocher pour ajouter, décocher pour retirer. Les outils d''administration sont ajoutés avec chaque rôle. Un ajout ou un retrait peut demander un redémarrage.' $groups -Search
    if (-not $r) { return $null }
    $c = Get-FeatureChanges $feats $r
    $name = @{}; foreach ($f in $feats) { $name[$f.Name] = $f.Display }
    if ($c.Remove.Count) {
        $list = ($c.Remove | ForEach-Object { "•  $($name[$_])" }) -join "`n"
        if ((Show-XMessage "Retirer ces rôles et fonctionnalités du serveur ?`n`n$list`n`nCe qui en dépend cesse de fonctionner (partages, sites, impression…). Vérifier avec le client avant." 'XPhare · Rôles et fonctionnalités' 'YesNo' 'Warning') -ne 'Yes') { return $null }
    }
    @{ Add = $c.Add; Remove = $c.Remove; Names = @{} + $name }
}

function Set-ServerFeatures($Prep) {
    $add = @($Prep.Add); $rem = @($Prep.Remove)
    if (-not $add.Count -and -not $rem.Count) { return 'Aucun changement' }
    $lit = { param($l) "@($(($l | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', '))" }
    $body = @"
Import-Module ServerManager -ErrorAction Stop
`$add = $(& $lit $add); `$rem = $(& $lit $rem)
if (`$add.Count) {
    Write-Host ('Ajout : ' + (`$add -join ', '))
    `$r = Install-WindowsFeature -Name `$add -IncludeManagementTools -ErrorAction Stop
    if (-not `$r.Success) { throw "Ajout non terminé (code `$(`$r.ExitCode))" }
}
if (`$rem.Count) {
    Write-Host ('Retrait : ' + (`$rem -join ', '))
    `$r = Uninstall-WindowsFeature -Name `$rem -ErrorAction Stop
    if (-not `$r.Success) { throw "Retrait non terminé (code `$(`$r.ExitCode))" }
}
"@
    foreach ($n in $add) { Write-Log "  Ajout : $($Prep.Names[$n]) ($n)" }
    foreach ($n in $rem) { Write-Log "  Retrait : $($Prep.Names[$n]) ($n)" }
    $pending = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    $wasPending = Test-Path $pending
    if ((Invoke-Elevated $body -Plan 'Rôles et fonctionnalités') -ne 0) { throw "Rôles et fonctionnalités : échec$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
    # Annoncé seulement si ce changement le demande (un redémarrage déjà en attente avant n'est pas de son fait).
    $reboot = -not $wasPending -and (Test-Path $pending)
    "$($add.Count) ajouté(s), $($rem.Count) retiré(s)$(if ($reboot) { ' · redémarrage nécessaire pour terminer' })"
}

# --- Services -----------------------------------------------------------------------------------------------------
# Services vitaux : jamais proposés à la désactivation (Windows, réseau, domaine, Bureau à distance, mises à jour).
function Get-VitalServices {
    'RpcSs', 'DcomLaunch', 'RpcEptMapper', 'LSM', 'SamSs', 'EventLog', 'Winmgmt', 'PlugPlay', 'Power', 'ProfSvc', 'BFE', 'mpssvc', 'CryptSvc',
    'Dnscache', 'Dhcp', 'nsi', 'NlaSvc', 'netprofm', 'Wcmsvc', 'gpsvc', 'Schedule', 'LanmanServer', 'LanmanWorkstation', 'Netlogon', 'NTDS', 'Kdc', 'DNS',
    'DFSR', 'IsmServ', 'W32Time', 'TermService', 'UmRdpService', 'SessionEnv', 'TrustedInstaller', 'msiserver', 'wuauserv', 'WinRM', 'KeyIso',
    'BrokerInfrastructure', 'SystemEventsBroker', 'CoreMessagingRegistrar', 'StateRepository', 'UserManager', 'TimeBrokerSvc', 'VaultSvc', 'WinDefend'
}

# Changements conseillés (Name, Mode, Why). $Ctx : IsDc, IsDomain, SharedPrinters.
function Get-ServerServiceAdvice($Services, [hashtable]$Ctx) {
    $by = @{}; foreach ($s in $Services) { $by["$($s.Name)"] = $s }
    $out = [ordered]@{}
    foreach ($e in Get-EssentialServices) {
        if ($e.Client -or ($e.Domain -and -not $Ctx.IsDomain)) { continue }
        $s = $by[$e.Name]
        if ($s -and "$($s.StartMode)" -eq 'Disabled') { $out[$e.Name] = @{ Name = $e.Name; Mode = $(if ($Ctx.IsDc -and $e.ModeDc) { $e.ModeDc } else { $e.Mode }); Why = "indispensable : $($e.Why)" } }
    }
    if ($Ctx.IsDc) {
        $sp = $by['Spooler']
        if ($sp -and "$($sp.StartMode)" -ne 'Disabled' -and -not $Ctx.SharedPrinters) { $out['Spooler'] = @{ Name = 'Spooler'; Mode = 'Disabled'; Why = 'contrôleur de domaine sans imprimante partagée : faille PrintNightmare' } }
        $wt = $by['W32Time']
        if ($wt -and "$($wt.StartMode)" -ne 'Auto') { $out['W32Time'] = @{ Name = 'W32Time'; Mode = 'Automatic'; Why = 'heure du domaine fournie par le contrôleur' } }
    }
    foreach ($n in 'XblAuthManager', 'XblGameSave', 'MapsBroker', 'lfsvc', 'icssvc', 'WMPNetworkSvc') {
        $s = $by[$n]
        if ($s -and "$($s.StartMode)" -ne 'Disabled' -and -not $out.Contains($n)) { $out[$n] = @{ Name = $n; Mode = 'Disabled'; Why = 'inutile sur un serveur' } }
    }
    @($out.Values)
}

function ConvertTo-ServiceModeName([string]$StartMode) { switch ($StartMode) { 'Auto' { 'Automatic' } 'Disabled' { 'Disabled' } default { 'Manual' } } }

function Get-ServerServicesChoice {
    $StatusText.Text = 'Préparation · lecture des services…'
    $svcs = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)
    if (-not $svcs.Count) { [void](Show-XMessage 'Liste des services illisible (WMI) : lancer d''abord « Réparer WMI ».' 'XPhare · Services' 'OK' 'Warning'); return $null }
    $shared = try { @(Get-Printer -ErrorAction Stop | Where-Object Shared).Count -gt 0 } catch { $true }   # illisible : aucun conseil sur l'impression
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $advice = @(Get-ServerServiceAdvice $svcs @{ IsDc = [bool](Get-Service NTDS -ErrorAction SilentlyContinue); IsDomain = [bool]$cs.PartOfDomain; SharedPrinters = $shared })
    $vital = @(Get-VitalServices)
    $fr = @{ Auto = 'automatique'; Manual = 'manuel'; Disabled = 'désactivé' }
    $rows = foreach ($s in $svcs | Sort-Object DisplayName) {
        $a = @($advice | Where-Object { $_.Name -eq "$($s.Name)" })[0]
        [pscustomobject]@{ Name = "$($s.Name)"; Display = "$($s.DisplayName)"; Current = "$($fr["$($s.StartMode)"]) · $(if ("$($s.State)" -eq 'Running') { 'démarré' } else { 'arrêté' })"
                           Want = $(if ($a) { $a.Mode } else { '' }); Why = $(if ($a) { $a.Why }); NoDisable = $vital -contains "$($s.Name)"; Advised = [bool]$a }
    }
    $r = Show-ServiceModeDialog @($rows)
    if ($null -eq $r) { return $null }
    $by = @{}; foreach ($s in $svcs) { $by["$($s.Name)"] = $s }
    $changes = @(foreach ($n in $r.Keys) { if ($by[$n] -and $r[$n] -ne (ConvertTo-ServiceModeName "$($by[$n].StartMode)")) { @{ Name = $n; Display = "$($by[$n].DisplayName)"; Mode = $r[$n] } } })
    if ($changes.Count) {
        $label = @{ Automatic = 'automatique'; Manual = 'manuel'; Disabled = 'désactivé' }
        $list = ($changes | ForEach-Object { "•  $($_.Display) : $($label[$_.Mode])" }) -join "`n"
        if ((Show-XMessage "Changer le démarrage de ces services ?`n`n$list`n`nUn service désactivé est aussi arrêté ; un service automatique est démarré." 'XPhare · Services du serveur' 'YesNo' 'Question') -ne 'Yes') { return $null }
    }
    @{ Changes = $changes }
}

function Set-ServerServices($Prep) {
    $changes = @($Prep.Changes)
    if (-not $changes.Count) { return 'Aucun changement' }
    $list = ($changes | ForEach-Object { "@{ N = $(ConvertTo-PsLiteral $_.Name); M = $(ConvertTo-PsLiteral $_.Mode) }" }) -join ', '
    $body = @"
`$failed = @()
foreach (`$c in @($list)) {
    try {
        if (`$c.M -eq 'Disabled') { Stop-Service -Name `$c.N -Force -ErrorAction SilentlyContinue }
        Set-Service -Name `$c.N -StartupType `$c.M -ErrorAction Stop
        if (`$c.M -eq 'Automatic') { Start-Service -Name `$c.N -ErrorAction Stop }
        Write-Host "`$(`$c.N) : `$(`$c.M)"
    }
    catch { `$failed += "`$(`$c.N) : `$(`$_.Exception.Message)" }
}
if (`$failed.Count) { throw (`$failed -join ' · ') }
"@
    foreach ($c in $changes) { Write-Log "  Service $($c.Display) : $($c.Mode)" }
    if ((Invoke-Elevated $body -Plan 'Services du serveur') -ne 0) { throw "Services : $(if ($script:ElevatedError) { $script:ElevatedError } else { 'échec' })" }
    "$($changes.Count) service(s) modifié(s)"
}
#endregion
