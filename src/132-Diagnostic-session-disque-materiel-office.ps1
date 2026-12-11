function Get-DiagLogon {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue

    # Profil temporaire (bureau vide, fichiers « disparus ») ou profil en double (.bak) qui y mène.
    $pl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $bak = @(Get-ChildItem $pl -ErrorAction SilentlyContinue | Where-Object PSChildName -like '*.bak' | ForEach-Object {
        $s = $_.PSChildName -replace '\.bak$', ''
        try { (New-Object Security.Principal.SecurityIdentifier $s).Translate([Security.Principal.NTAccount]).Value } catch { $s } })
    $temp = $env:USERPROFILE -match '\\TEMP(\.|$)'
    $events = @(Get-DiagEvents 'Application' 'Microsoft-Windows-User Profiles Service' 1511, 1515)
    if ($temp -or $events.Count) {
        & $add 'Profil utilisateur' 'err' ("$(if ($temp) { "Session ouverte sur un profil temporaire ($env:USERPROFILE) : bureau vide, fichiers invisibles, rien n'est gardé à la fermeture" } else { "{0} ouverture(s) en profil temporaire ces 30 jours (dernière le {1:dd/MM})" -f $events.Count, $events[0].TimeCreated })$(if ($bak.Count) { " · profil en double : $($bak -join ', ')" }) · ne rien supprimer : à réparer dans le registre (ProfileList) puis redémarrer")
    }
    elseif ($bak.Count) { & $add 'Profil utilisateur' 'warn' "Profil en double (.bak) pour $($bak -join ', ') : ouverture en profil temporaire possible" }
    else { & $add 'Profil utilisateur' 'ok' "$env:USERPROFILE · aucun profil temporaire ni en double" }

    if ($cs.PartOfDomain) {
        # Durée d'application des stratégies à l'ouverture de session (5 dernières), et erreurs des 7 derniers jours.
        $gp = @(Get-DiagEvents 'Microsoft-Windows-GroupPolicy/Operational' -Id 8001 -Days 14 | Select-Object -First 5)
        if ($gp.Count) {
            $sec = @($gp | ForEach-Object { [double](([xml]$_.ToXml()).Event.EventData.Data | Where-Object Name -eq 'PolicyElaspedTimeInSeconds').'#text' })
            $avg = ($sec | Measure-Object -Average).Average
            & $add 'Stratégies de groupe à la connexion' $(if ($avg -gt 90) { 'err' } elseif ($avg -gt 30) { 'warn' } else { 'ok' }) (
                '{0:N0} s en moyenne, dernière {1:N0} s{2}' -f $avg, $sec[0], $(if ($avg -gt 30) { ' · ouverture de session lente : réseau lent au démarrage, contrôleur éloigné ou stratégie trop lourde (scripts, imprimantes, lecteurs)' }))
        }
        $gpErr = @(Get-DiagEvents 'System' 'Microsoft-Windows-GroupPolicy' 1129, 1058, 1030, 1085, 1096, 1053, 1054, 1055 -Days 7)
        & $add 'Erreurs de stratégies · 7 jours' $(if ($gpErr.Count) { 'warn' } else { 'ok' }) $(
            if ($gpErr.Count) { "{0} · dernière le {1:dd/MM à HH:mm} : {2}" -f $gpErr.Count, $gpErr[0].TimeCreated, (($gpErr[0].Message -split "`r?`n")[0]) } else { 'Aucune' })

        # Contrôleur de domaine utilisé, son temps de réponse, et date de la dernière application des stratégies.
        $dcName = try { [DirectoryServices.ActiveDirectory.Domain]::GetComputerDomain().FindDomainController().Name } catch { $null }
        $lastGp = @(Get-DiagEvents 'Microsoft-Windows-GroupPolicy/Operational' -Id 8001, 8004, 8005 -Days 60 | Select-Object -First 1)
        $sw = [Diagnostics.Stopwatch]::StartNew(); $ldap = if ($dcName) { Test-TcpPort $dcName 389 3000 } else { $false }; $ms = $sw.Elapsed.TotalMilliseconds
        $ageH = if ($lastGp.Count) { ((Get-Date) - $lastGp[0].TimeCreated).TotalHours } else { $null }
        $state = if (-not $dcName -or -not $ldap) { 'err' } elseif ($ms -gt 150 -or ($null -ne $ageH -and $ageH -gt 72)) { 'warn' } else { 'ok' }
        & $add 'Contrôleur de domaine' $state ('{0}{1}' -f $(if ($dcName -and $ldap) { "$dcName répond en {0:N0} ms$(if ($ms -gt 150) { ' : lent (site distant, VPN ou réseau chargé), ouverture de session plus longue' })" -f $ms } elseif ($dcName) { "$dcName trouvé mais ne répond pas (port 389)" } else { 'aucun contrôleur joignable : PC hors du réseau du client ou VPN coupé' }),
            $(if ($null -ne $ageH) { ' · stratégies appliquées il y a {0} (le {1:dd/MM à HH:mm}){2}' -f $(if ($ageH -lt 48) { '{0:N0} h' -f $ageH } else { '{0:N0} jours' -f ($ageH / 24) }), $lastGp[0].TimeCreated, $(if ($ageH -gt 72) { ' : PC rarement sur le réseau du client, nouvelles stratégies non reçues (gpupdate /force sur place)' }) } elseif (-not $IsAdmin) { ' · dernière application des stratégies lisible en administrateur' } else { ' · aucune application des stratégies enregistrée sur 60 jours' }))

        # Compte du domaine : mot de passe, verrouillage, mauvais essais (lu dans l'annuaire, sans droits particuliers).
        try {
            $ds = New-Object DirectoryServices.DirectorySearcher
            $ds.Filter = "(&(objectCategory=person)(sAMAccountName=$env:USERNAME))"
            foreach ($p in 'pwdlastset', 'lockouttime', 'badpwdcount', 'badpasswordtime', 'msds-userpasswordexpirytimecomputed', 'useraccountcontrol', 'msds-user-account-control-computed') { [void]$ds.PropertiesToLoad.Add($p) }
            $u = $ds.FindOne()
            if ($u) {
                $get = { param($n) $v = $u.Properties[$n]; if ($v.Count) { $v[0] } }
                $parts = @(); $state = 'ok'
                $set = & $get 'pwdlastset'; if ($set) { $parts += 'mot de passe changé le {0:dd/MM/yyyy}' -f [datetime]::FromFileTime($set) }
                $exp = & $get 'msds-userpasswordexpirytimecomputed'
                if ($exp -and $exp -lt [int64]::MaxValue -and $exp -gt 0) {
                    $e = [datetime]::FromFileTime($exp); $parts += 'expire le {0:dd/MM/yyyy}' -f $e
                    if ($e -lt (Get-Date)) { $state = 'err'; $parts += 'mot de passe expiré' } elseif ($e -lt (Get-Date).AddDays(7)) { $state = 'warn'; $parts += 'à changer bientôt' }
                }
                elseif ((& $get 'useraccountcontrol') -band 0x10000) { $parts += "n'expire jamais" }
                # lockoutTime reste renseigné après la fin du verrouillage : le drapeau calculé (0x10) dit s'il est encore actif.
                $lockNow = & $get 'msds-user-account-control-computed'
                $lock = & $get 'lockouttime'; if ($lock -gt 0 -and ($null -eq $lockNow -or ($lockNow -band 0x10))) { $state = 'err'; $parts += 'compte VERROUILLÉ depuis le {0:dd/MM à HH:mm}' -f [datetime]::FromFileTime($lock) }
                $bad = & $get 'badpwdcount'
                if ($bad -gt 0) { if ($state -eq 'ok') { $state = 'warn' }; $bt = & $get 'badpasswordtime'; $parts += "$bad mauvais mot(s) de passe récent(s)$(if ($bt) { ' (dernier le {0:dd/MM à HH:mm})' -f [datetime]::FromFileTime($bt) })" }
                & $add "Compte $env:USERDOMAIN\$env:USERNAME" $state ($parts -join ' · ') $null 'compte-domaine'
            }
        }
        catch { & $add "Compte $env:USERDOMAIN\$env:USERNAME" 'warn' "Annuaire injoignable : $($_.Exception.Message)" $null 'compte-domaine' }
    }

    # Identifiants enregistrés : un ancien mot de passe gardé ici (partage, Outlook, téléphone) verrouille le compte.
    $targets = @(& cmdkey.exe /list 2>$null | ForEach-Object { if ($_ -match '^\s*(Cible|Target)\s*:\s*(.+)$') { $Matches[2].Trim() } })
    $domainCreds = @($targets | Where-Object { $_ -match '^Domain:' -and $_ -notmatch 'MicrosoftAccount|WindowsLive' })
    & $add 'Identifiants enregistrés' $(if ($domainCreds.Count -and $rows.Where({ $_.Label -like 'Compte *' -and $_.State -ne 'ok' }).Count) { 'warn' } else { 'ok' }) (
        "$($targets.Count) identifiant(s), dont $($domainCreds.Count) pour des serveurs ou partages$(if ($domainCreds.Count) { " ($(($domainCreds | Select-Object -First 4 | ForEach-Object { $_ -replace '^Domain:(target=)?', '' }) -join ', '))" }) · après un changement de mot de passe, supprimer ceux qui gardent l'ancien (cause classique de compte verrouillé)")
    , $rows
}

# Ce qui occupe C: : éléments connus, nettoyables ou non (Cleanable). Partagé avec le nettoyage proposé en correction.
function Get-DiskItems {
    $w = $env:SystemRoot; $la = $env:LOCALAPPDATA
    $defs = @(
        @('UserTemp', "Fichiers temporaires du compte $env:USERNAME", @($env:TEMP), $true),
        @('WinTemp', 'Fichiers temporaires de Windows', @("$w\Temp"), $true),
        @('WuCache', 'Téléchargements de Windows Update', @("$w\SoftwareDistribution\Download"), $true),
        @('Dumps', "Fichiers d'erreur (écrans bleus)", @("$w\MEMORY.DMP", "$w\Minidump", "$w\LiveKernelReports"), $true),
        @('Teams', 'Cache de Teams', @("$la\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams", "$env:APPDATA\Microsoft\Teams"), $true),
        @('DeliveryOpt', "Cache d'optimisation de la distribution", @("$w\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"), $true),
        @('RecycleBin', 'Corbeille', @("$env:SystemDrive\`$Recycle.Bin"), $true),
        @('Hiberfil', 'Fichier de veille prolongée', @("$env:SystemDrive\hiberfil.sys"), $true),
        @('WinOld', 'Ancienne installation de Windows', @("$env:SystemDrive\Windows.old", "$env:SystemDrive\`$Windows.~BT"), $false),
        @('Downloads', "Téléchargements de $env:USERNAME", @("$env:USERPROFILE\Downloads"), $false),
        @('Outlook', 'Fichiers de données Outlook', @("$la\Microsoft\Outlook"), $false),
        @('Pagefile', "Fichier d'échange", @("$env:SystemDrive\pagefile.sys", "$env:SystemDrive\swapfile.sys"), $false)
    )
    foreach ($d in $defs) {
        $size = [int64]0
        foreach ($p in $d[2]) {
            $i = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            if ($i -is [IO.FileInfo]) { $size += $i.Length } elseif ($i) { $size += Get-FolderSize $p }
        }
        [pscustomobject]@{ Key = $d[0]; Label = $d[1]; Paths = $d[2]; Size = $size; Cleanable = $d[3] }
    }
}

function Get-DiagDisk {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $c = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
    if (-not $c) { & $add 'Disque système' 'warn' "Lecteur $env:SystemDrive illisible (WMI)"; return , $rows }
    $free = $c.FreeSpace / 1GB; $pct = [double]$c.FreeSpace / [math]::Max([double]1, [double]$c.Size)
    $items = @(Get-DiskItems | Where-Object { $_.Size -gt 50MB } | Sort-Object Size -Descending)
    $clean = ($items | Where-Object Cleanable | Measure-Object Size -Sum).Sum / 1GB
    & $add 'Espace libre sur C:' $(if ($free -lt 5 -or $pct -lt 0.05) { 'err' } elseif ($free -lt 15 -or $pct -lt 0.1) { 'warn' } else { 'ok' }) (
        '{0:N1} Go libres sur {1:N0} Go ({2:P0}) · {3:N1} Go récupérables sans risque' -f $free, ($c.Size / 1GB), $pct, $clean) $(if ($clean -gt 0.5) { 'DiskClean' })
    if ($items.Count) {
        & $add 'Ce qui prend de la place' 'ok' (($items | Select-Object -First 9 | ForEach-Object { '{0} {1:N1} Go{2}' -f $_.Label, ($_.Size / 1GB), $(if (-not $_.Cleanable) { ' (à trier à la main)' }) }) -join ' · ') $(if ($clean -gt 0.5) { 'DiskClean' })
    }
    $mine = foreach ($f in @(@('Desktop', 'Bureau'), @('MyDocuments', 'Documents'), @('MyPictures', 'Images'), @('MyVideos', 'Vidéos'), @('MyMusic', 'Musique'))) {
        $p = [Environment]::GetFolderPath($f[0])
        if ($p -and (Test-Path -LiteralPath $p) -and $p -like 'C:*') { [pscustomobject]@{ L = $f[1]; S = Get-FolderSize $p } }
    }
    $appdata = Get-FolderSize $env:LOCALAPPDATA
    & $add "Dossiers de $env:USERNAME" 'ok' ((@($mine | Sort-Object S -Descending | ForEach-Object { '{0} {1:N1} Go' -f $_.L, ($_.S / 1GB) }) + @('données des applications (AppData\Local) {0:N1} Go' -f ($appdata / 1GB))) -join ' · ') $null 'dossiers-compte'
    if ($IsAdmin) {
        $profiles = @(Get-ChildItem "$env:SystemDrive\Users" -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin 'Public', 'Default', 'Default User', 'All Users' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
            ForEach-Object { [pscustomobject]@{ N = $_.Name; S = Get-FolderSize $_.FullName } } | Sort-Object S -Descending)
        & $add 'Profils du poste' 'ok' ((@($profiles | Select-Object -First 6 | ForEach-Object { '{0} {1:N1} Go' -f $_.N, ($_.S / 1GB) })) -join ' · ')
        # Volume marqué « à vérifier » par Windows (corruption repérée) : vérification en lecture seule en un clic.
        $dirty = "$((& fsutil.exe dirty query $env:SystemDrive 2>$null) -join ' ')"
        if ($dirty) {
            $isDirty = $dirty -notmatch '\b(PAS|NOT)\b'
            & $add 'Système de fichiers C:' $(if ($isDirty) { 'err' } else { 'ok' }) $(if ($isDirty) { 'Marqué « à vérifier » par Windows : erreurs repérées sur le disque · lancer la vérification (bouton), réparation au prochain redémarrage si besoin' } else { 'Non marqué à vérifier · vérification en lecture seule possible (bouton) si des fichiers sont illisibles' }) 'DiskScan'
        }
    }
    , $rows
}

function Get-DiagHardware {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }

    # Disques : compteurs de fiabilité (température, heures, erreurs) lisibles en administrateur.
    foreach ($d in @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { "$($_.BusType)" -notin 'USB', 'SD', 'MMC', 'Virtual', 'File Backed Virtual' })) {
        $parts = @("$($d.FriendlyName) · $('{0:N0}' -f ($d.Size / 1GB)) Go · $($d.MediaType) $($d.BusType)"); $state = 'ok'
        # État calculé par Windows (SMART) : lisible sans droits administrateur.
        if ("$($d.HealthStatus)" -in 'Warning', 'Unhealthy') { $state = 'err'; $parts += "état signalé par Windows : $($d.HealthStatus) · sauvegarder et remplacer le disque" }
        if ($IsAdmin) {
            $rc = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            if ($rc) {
                if ($rc.Temperature) { $parts += "$($rc.Temperature) °C"; if ($rc.Temperature -ge 70) { $state = 'warn'; $parts += 'chaud : ventilation à vérifier' } }
                if ($rc.PowerOnHours) { $parts += '{0:N0} h de fonctionnement ({1:N1} ans)' -f $rc.PowerOnHours, ($rc.PowerOnHours / 8766) }
                if ($null -ne $rc.Wear) { $parts += "usure $($rc.Wear) %" }
                $errs = [int64]$rc.ReadErrorsUncorrected + [int64]$rc.WriteErrorsUncorrected
                if ($errs) { $state = 'err'; $parts += "$errs erreur(s) non corrigée(s) : sauvegarder et remplacer le disque" }
            }
        }
        else { $parts += 'température et heures lisibles en administrateur' }
        & $add 'Disque' $state ($parts -join ' · ')
    }

    # Mémoire : une seule barrette = simple canal (graphismes intégrés nettement plus lents), barrettes dépareillées.
    $mods = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
    $slots = (Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction SilentlyContinue | Measure-Object MemoryDevices -Sum).Sum
    if ($mods.Count) {
        $desc = ($mods | ForEach-Object { '{0} : {1:N0} Go {2} MHz {3}' -f $(if ($_.DeviceLocator) { $_.DeviceLocator } else { $_.BankLabel }), ($_.Capacity / 1GB), $(if ($_.ConfiguredClockSpeed) { $_.ConfiguredClockSpeed } else { $_.Speed }), $(if ("$($_.Manufacturer)".Trim() -in "", "Unknown", "Undefined") { "$($_.PartNumber)".Trim() } else { "$($_.Manufacturer)".Trim() }) }) -join ' · '
        $notes = @(); $state = 'ok'
        $soldered = $mods.Count -eq 1 -and $slots -le 1
        if ($mods.Count -eq 1 -and -not $soldered) { $state = 'warn'; $notes += 'une seule barrette : mémoire en simple canal, graphismes et performances réduits · ajouter une barrette identique' }
        if (@($mods | ForEach-Object Capacity | Sort-Object -Unique).Count -gt 1 -or @($mods | ForEach-Object Speed | Sort-Object -Unique).Count -gt 1) { $state = 'warn'; $notes += 'barrettes dépareillées : la plus lente impose sa vitesse, double canal partiel' }
        & $add 'Mémoire (barrettes)' $state ("$($mods.Count) barrette(s) sur $(if ($slots) { $slots } else { '?' }) emplacement(s) · $desc$(if ($notes.Count) { ' · ' + ($notes -join ' · ') })")
    }

    # Batterie : cycles et usure (rapport powercfg).
    if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) {
        $xml = Join-Path ([IO.Path]::GetTempPath()) "xphare_batterie_$([guid]::NewGuid().ToString('N')).xml"
        try {
            & powercfg.exe /batteryreport /xml /output $xml | Out-Null
            $b = @(([xml](Get-Content -LiteralPath $xml -Raw)).BatteryReport.Batteries.Battery | Where-Object { [double]$_.DesignCapacity -gt 0 })
            foreach ($x in $b) {
                $health = [double]$x.FullChargeCapacity / [double]$x.DesignCapacity
                & $add 'Batterie' $(if ($health -lt 0.5) { 'err' } elseif ($health -lt 0.7) { 'warn' } else { 'ok' }) (
                    '{0} {1} · {2:P0} de la capacité d''origine · {3} cycle(s){4}' -f "$($x.Manufacturer)".Trim(), "$($x.Id)".Trim(), $health, $(if ($x.CycleCount) { $x.CycleCount } else { '?' }), $(if ($health -lt 0.7) { ' · autonomie réduite : batterie à remplacer' }))
            }
        }
        catch { & $add 'Batterie' 'warn' 'Capacité illisible (rapport powercfg impossible)' }
        finally { try { [IO.File]::Delete($xml) } catch { } }
    }

    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $hv = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).HypervisorPresent
    if ($cpu) {
        & $add 'Processeur' 'ok' ('{0} · {1} cœurs, {2} threads · virtualisation {3}' -f "$($cpu.Name)".Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors, $(if ($hv -or $cpu.VirtualizationFirmwareEnabled) { 'activée' } else { 'désactivée dans le BIOS (nécessaire pour Hyper-V, WSL, Bac à sable et certains logiciels)' }))
    }

    # Cartes virtuelles (Bureau à distance, Hyper-V, écrans indirects) : pas de pilote à mettre à jour.
    foreach ($g in @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Remote Display|Hyper-V|Virtual|Indirect' })) {
        $basic = $g.Name -match 'Basic Display|De base'
        $age = if ($g.DriverDate) { ((Get-Date) - $g.DriverDate).TotalDays / 365.25 } else { 0 }
        & $add 'Carte graphique' $(if ($basic) { 'err' } elseif ($age -gt 2) { 'warn' } else { 'ok' }) (
            "$($g.Name) · pilote $($g.DriverVersion)$(if ($g.DriverDate) { ' du {0:dd/MM/yyyy}' -f $g.DriverDate })$(if ($basic) { ' · aucun pilote graphique installé : affichage lent, un seul écran, résolution limitée' } elseif ($age -gt 2) { ' · pilote de plus de 2 ans : écrans externes et visios peuvent en souffrir' })")
    }

    # Stations d'accueil, Thunderbolt et USB4 : état et périphériques USB en erreur.
    $docks = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'Dock|Thunderbolt|USB4' -and $_.Class -notin 'SoftwareComponent', 'Extension' })
    $usbBad = @(Get-PnpDevice -PresentOnly -Class USB -ErrorAction SilentlyContinue | Where-Object { "$($_.Status)" -in 'Error', 'Degraded' })
    if ($docks.Count -or $usbBad.Count) {
        & $add 'Station d''accueil et USB' $(if ($usbBad.Count -or ($docks | Where-Object { "$($_.Status)" -ne 'OK' })) { 'warn' } else { 'ok' }) (
            "$(if ($docks.Count) { ($docks | Select-Object -First 4 | ForEach-Object { "$($_.FriendlyName) ($($_.Status))" }) -join ', ' } else { 'aucune station détectée' })$(if ($usbBad.Count) { " · USB en erreur : $(($usbBad | ForEach-Object FriendlyName) -join ', ') · rebrancher, autre port, micrologiciel de la station" })")
    }

    if ($IsAdmin) {
        $tz = @(Get-CimInstance -Namespace root\wmi MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue | ForEach-Object { [math]::Round($_.CurrentTemperature / 10 - 273.15) } | Where-Object { $_ -gt 0 -and $_ -lt 120 })
        if ($tz.Count) { $t = ($tz | Measure-Object -Maximum).Maximum; & $add 'Température (capteur de la carte mère)' $(if ($t -ge 85) { 'err' } elseif ($t -ge 75) { 'warn' } else { 'ok' }) "$t °C$(if ($t -ge 75) { ' · chaud : nettoyer les aérations, vérifier le ventilateur' })" }
    }

    # Veille : ce qui l'empêche maintenant (administrateur), réveils des 7 derniers jours et leur source, appareils autorisés à réveiller.
    $wakes = @(Get-DiagEvents 'System' 'Microsoft-Windows-Power-Troubleshooter' 1 -Days 7)
    $src = @($wakes | ForEach-Object { if ($_.Message -match '(?:Source de (?:sortie de veille|réveil)|Wake Source)\s*:\s*(.+)') { $Matches[1].Trim() } else { 'inconnue' } })
    $night = @($wakes | Where-Object { $_.TimeCreated.Hour -lt 6 -or $_.TimeCreated.Hour -ge 22 })
    $parts = @(); $state = 'ok'
    if ($IsAdmin) {
        $block = @(& powercfg.exe /requests 2>$null | Where-Object { $_ -match '^\s*\[' } | ForEach-Object { $_.Trim() })
        if ($block.Count) { $state = 'warn'; $parts += "empêchent la veille maintenant : $(($block | Select-Object -First 4) -join ' ; ')" }
        $timers = @(& powercfg.exe /waketimers 2>$null | Where-Object { $_ -match '^\s*(Minuterie|Timer)\b' })
        if ($timers.Count) { $parts += "$($timers.Count) minuterie(s) de réveil programmée(s) (tâches planifiées, mises à jour)" }
    }
    $armed = @(& powercfg.exe /devicequery wake_armed 2>$null | Where-Object { $_ -and $_ -notmatch '^\s*(NONE|AUCUN)' } | ForEach-Object { $_.Trim() })
    $parts += '{0} réveil(s) sur 7 jours{1}{2}' -f $wakes.Count, $(if ($night.Count) { " dont $($night.Count) la nuit" }), $(if ($src.Count) { ' · sources : ' + (($src | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) ×$($_.Count)" }) -join ', ') })
    if ($armed.Count) { $parts += "peuvent réveiller le PC : $(($armed | Select-Object -First 4) -join ', ')" }
    if ($night.Count -ge 2) { $state = 'warn'; $parts += 'réveils nocturnes : décocher « Autoriser ce périphérique à sortir l''ordinateur du mode veille » (souris, carte réseau) et vérifier les tâches planifiées' }
    & $add 'Veille et réveils' $state ($parts -join ' · ')

    # Périphériques USB qui se reconnectent sans cesse (faux contact, câble, hub, mise en veille USB) : démarrages répétés sur 7 jours.
    $starts = @(Get-DiagEvents 'Microsoft-Windows-Kernel-PnP/Configuration' -Id 410 -Days 7 | ForEach-Object { if ($_.Message -match '(USB\\\S+|HID\\\S+)') { $Matches[1].TrimEnd('.', ',') } })
    $flap = @($starts | Group-Object | Where-Object Count -ge 8 | Sort-Object Count -Descending)
    $q = "$((& powercfg.exe /q SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 2>$null) -join ' ')"
    $vals = @([regex]::Matches($q, ':\s*0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
    $suspend = $vals.Count -ge 2 -and ($vals[-2] -eq 1 -or $vals[-1] -eq 1)
    if ($flap.Count) {
        $names = foreach ($g in $flap | Select-Object -First 4) { $d = Get-PnpDevice -InstanceId $g.Name -ErrorAction SilentlyContinue; "$(if ($d.FriendlyName) { $d.FriendlyName } else { $g.Name }) ×$($g.Count)" }
        & $add 'USB qui se reconnectent · 7 jours' 'warn' ("$($names -join ', ') · faux contact, câble ou hub USB, port de la station d'accueil$(if ($suspend) { ' · la mise en veille sélective USB est active : la couper (bouton) règle souvent ces déconnexions' })") $(if ($suspend) { 'UsbSuspendOff' })
    }
    else { & $add 'USB qui se reconnectent · 7 jours' 'ok' "Aucun périphérique qui décroche$(if ($vals.Count -ge 2) { " · mise en veille sélective USB $(if ($suspend) { 'active' } else { 'coupée' })" })" }

    # Garantie enregistrée sur le poste par l'outil du constructeur (sinon : bouton « Garantie du constructeur »).
    $w = Format-WarrantyRow (Get-LocalWarranty)
    if ($w) {
        & $add $w.Label $w.State "$($w.Detail)$(if ($w.State -ne 'ok') { ' · prévoir le remplacement ou une extension de garantie' })"
        if ($w.State -ne 'ok') { $rows[$rows.Count - 1] | Add-Member NoteProperty Manual $true }   # démarche commerciale : pas de réparation
    }
    , $rows
}

function Get-DiagPrint {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $spool = Get-Service Spooler -ErrorAction SilentlyContinue
    if ("$($spool.Status)" -ne 'Running') { & $add "Service d'impression" 'err' 'Arrêté : aucune impression possible' 'SpoolerStart'; return , $rows }
    $stuck = @(Get-CimInstance Win32_PrintJob -ErrorAction SilentlyContinue | Where-Object { $_.TimeSubmitted -and ((Get-Date) - $_.TimeSubmitted).TotalMinutes -gt 10 })
    & $add "File d'impression" $(if ($stuck.Count) { 'err' } else { 'ok' }) $(
        if ($stuck.Count) { "$($stuck.Count) impression(s) bloquée(s) depuis plus de 10 min : $(($stuck | ForEach-Object { ($_.Name -split ',')[0] } | Sort-Object -Unique) -join ', ')" } else { 'Aucune impression bloquée' }) $(if ($stuck.Count) { 'Spooler' })

    $printers = @(Get-Printer -ErrorAction SilentlyContinue | Where-Object { $_.PortName -notmatch '^(PORTPROMPT|nul|XPS|SHRFAX|FILE|ONENOTE|Microsoft\.)' -and $_.Name -notmatch 'PDF|XPS|OneNote|Fax' })
    $def = (Get-CimInstance Win32_Printer -Filter 'Default=TRUE' -ErrorAction SilentlyContinue).Name
    $legacy = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Windows' -ErrorAction SilentlyContinue).LegacyDefaultPrinterMode
    & $add 'Imprimante par défaut' $(if ($legacy -ne 1) { 'warn' } else { 'ok' }) (
        "« $(if ($def) { $def } else { 'aucune' }) »$(if ($legacy -ne 1) { ' · Windows change l''imprimante par défaut selon la dernière utilisée : à désactiver pour qu''elle reste fixe' })") $(if ($legacy -ne 1) { 'PrintDefault' })
    if (-not $printers.Count) { & $add 'Imprimantes' 'warn' 'Aucune imprimante installée (hors PDF et OneNote)'; return , $rows }

    $ports = @{}; foreach ($p in Get-CimInstance Win32_TCPIPPrinterPort -ErrorAction SilentlyContinue) { $ports[$p.Name] = $p }
    $status = @{ Offline = 'hors ligne'; Error = 'en erreur'; PaperJam = 'bourrage'; PaperOut = 'plus de papier'; TonerLow = 'toner bas'; NoToner = 'plus de toner'; DoorOpen = 'capot ouvert'; Paused = 'en pause'; UserIntervention = 'intervention nécessaire sur l''imprimante' }
    foreach ($p in $printers) {
        $parts = @(); $state = 'ok'
        if ($p.PortName -like 'WSD-*') { $state = 'warn'; $parts += 'port WSD : instable (imprimante perdue après un changement d''adresse ou une veille) · la réinstaller sur un port TCP/IP standard vers son adresse IP' }
        elseif ($ports[$p.PortName]) {
            $tp = $ports[$p.PortName]; $num = if ($tp.Protocol -eq 2) { 515 } elseif ($tp.PortNumber) { [int]$tp.PortNumber } else { 9100 }
            $ok = Test-TcpPort $tp.HostAddress $num 1500
            if (-not $ok) { $state = 'err' }
            $parts += "$($tp.HostAddress):$num $(if ($ok) { 'joignable' } else { 'injoignable : imprimante éteinte, adresse changée ou réseau' })"
        }
        elseif ("$($p.Type)" -eq 'Connection') {
            $srv = "$($p.ComputerName)".Trim('\')
            $ok = $srv -and (Test-TcpPort $srv 445 1500)
            if (-not $ok) { $state = 'err' }
            $parts += "partagée par $srv $(if ($ok) { 'joignable' } else { 'injoignable' })"
        }
        else { $parts += "port $($p.PortName)" }
        $parts += "pilote $($p.DriverName)"
        if ($p.DriverName -match 'Microsoft (IPP|PCL6|PS) Class') { if ($state -eq 'ok') { $state = 'warn' }; $parts += 'pilote générique de Windows : recto-verso, bacs et agrafage souvent absents, installer le pilote du fabricant' }
        $st = "$($p.PrinterStatus)"
        if ($st -and $st -ne 'Normal' -and $status[$st]) { if ($state -eq 'ok') { $state = 'warn' }; $parts += "état : $($status[$st])" }
        & $add "$($p.Name)$(if ($p.Name -eq $def) { ' · par défaut' })" $state ($parts -join ' · ') $null 'imprimante'
    }
    , $rows
}

# Bureau à distance : déconnexions du client (ce PC vers un serveur) et des sessions reçues (ce PC comme poste du bureau),
# classées par cause, avec la raison et la solution. Raisons : codes de déconnexion du client Windows (événement 1026).
function Get-DiagRdp {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $codes = @{
        1 = 'Utilisateur', 'fenêtre fermée par l''utilisateur'
        2 = 'Serveur', 'session fermée ou déconnectée depuis le serveur'
        3 = 'Serveur', 'session coupée par le serveur (délai d''inactivité, limite de session, administrateur ou même compte ouvert ailleurs)'
        260 = 'Connexion', 'nom du serveur introuvable (DNS)'; 520 = 'Connexion', 'serveur introuvable'; 1288 = 'Connexion', 'nom du serveur introuvable (DNS)'; 1540 = 'Connexion', 'nom du serveur introuvable'
        516 = 'Connexion', 'serveur injoignable (éteint, port fermé, pare-feu ou VPN coupé)'; 776 = 'Connexion', 'adresse du serveur invalide'; 2052 = 'Connexion', 'adresse du serveur invalide'
        264 = 'Réseau', 'délai dépassé : le serveur ne répondait plus'; 772 = 'Réseau', 'envoi impossible sur le réseau'; 1028 = 'Réseau', 'réception impossible sur le réseau'
        1796 = 'Réseau', 'délai dépassé'; 2308 = 'Réseau', 'connexion réseau coupée pendant la session'
        1030 = 'Sécurité', 'erreur de sécurité (certificat, chiffrement)'; 2056 = 'Sécurité', 'erreur de licence du serveur'; 2312 = 'Sécurité', 'délai de licence dépassé'
    }
    $log = 'Microsoft-Windows-TerminalServices-RDPClient/Operational'
    $events = @(Get-DiagEvents $log -Id 1024, 1026 -Days 60 | Sort-Object TimeCreated)
    $server = $null
    $sessions = foreach ($e in $events) {
        if ($e.Id -eq 1024) { $server = "$($e.Properties[1].Value)"; continue }
        $code = [int]"$($e.Properties[1].Value)"
        $c = $codes[$code]
        [pscustomobject]@{ Time = $e.TimeCreated; Server = $server; Code = $code; Kind = $(if ($c) { $c[0] } else { 'Autre' }); Text = $(if ($c) { $c[1] } else { "raison Windows n° $code" }) }
    }
    $sessions = @($sessions)
    if (-not $events.Count) { & $add 'Connexions Bureau à distance (ce PC vers un serveur)' 'ok' 'Aucune connexion Bureau à distance depuis ce PC ces 60 jours' }
    else {
        $servers = @($sessions | ForEach-Object Server | Where-Object { $_ } | Sort-Object -Unique)
        $summary = ($sessions | Group-Object Kind | Sort-Object Count -Descending | ForEach-Object { "$($_.Count) × $($_.Name.ToLower())" }) -join ', '
        & $add 'Connexions Bureau à distance (ce PC vers un serveur)' 'ok' ("Serveur(s) : $($servers -join ', ') · $($sessions.Count) déconnexion(s) en 60 jours : $summary · dernières : " + (($sessions | Sort-Object Time -Descending | Select-Object -First 4 | ForEach-Object { '{0:dd/MM HH:mm} {1}' -f $_.Time, $_.Text }) -join ' · '))

        # Coupures réseau : causes probables vérifiées sur ce PC (Wi-Fi, économie d'énergie de la carte, VPN), solution adaptée.
        $net = @($sessions | Where-Object Kind -eq 'Réseau')
        if ($net.Count) {
            $causes = @(); $fix = $null
            $wifi = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and ("$($_.PhysicalMediaType)" -match '802\.11|Wireless' -or $_.NdisPhysicalMedium -eq 9) } | Select-Object -First 1
            if ($wifi) {
                $sig = if (((Get-NetshLines 'wlan show interfaces') -join "`n") -match 'Signal\s*:\s*(\d+)\s*%') { [int]$Matches[1] }
                $causes += "connexion en Wi-Fi$(if ($sig) { " (signal $sig %)" })$(if ($sig -and $sig -lt 60) { ' trop faible' })"
            }
            $classKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
            foreach ($a in Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'loopback|npcap' }) {
                $k = Get-ChildItem $classKey -ErrorAction SilentlyContinue | Where-Object { (Get-ItemProperty $_.PSPath -Name NetCfgInstanceId -ErrorAction SilentlyContinue).NetCfgInstanceId -eq $a.InterfaceGuid } | Select-Object -First 1
                if ($k -and (([int](Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue).PnPCapabilities) -band 0x18) -ne 0x18) { $causes += "Windows peut éteindre la carte $($a.Name) pour économiser l'énergie"; $fix = 'NetPower' }
            }
            $vpn = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'VPN|TAP-|WireGuard|Fortinet|AnyConnect|PANGP|GlobalProtect|SonicWall|Wintun|TUN' })
            if ($vpn.Count) { $causes += "session passant par un VPN ($($vpn[0].InterfaceDescription))" }
            $udpOff = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services\Client' -ErrorAction SilentlyContinue).fClientDisableUDP -eq 1
            if (-not $fix -and -not $udpOff) { $fix = 'RdpNoUdp' }
            & $add 'Cause : coupures réseau pendant la session' $(if ($net.Count -ge 3) { 'err' } else { 'warn' }) (
                "Raison : $($net.Count) déconnexion(s) par perte de la liaison ($((($net | ForEach-Object Text | Sort-Object -Unique)) -join ', ')), dernière le $('{0:dd/MM à HH:mm}' -f ($net | Sort-Object Time -Descending)[0].Time)$(if ($causes.Count) { ' · sur ce PC : ' + ($causes -join ', ') }). " +
                "Solution : $(if ($fix -eq 'NetPower') { 'empêcher Windows d''éteindre la carte réseau (bouton), ' })$(if ($wifi) { 'brancher le PC en câble ou le rapprocher de la borne, ' })$(if (-not $udpOff) { 'forcer le Bureau à distance en TCP si les coupures continuent (plus stable via VPN ou Wi-Fi faible), ' })et lancer la Surveillance du réseau avec le serveur comme cible pour voir si la coupure vient du PC, de la box ou du serveur") $fix
        }
        $srv = @($sessions | Where-Object Kind -eq 'Serveur')
        if ($srv.Count) {
            & $add 'Cause : sessions fermées par le serveur' 'warn' ("Raison : $($srv.Count) fois, le serveur a mis fin à la session ($((($srv | ForEach-Object Text | Sort-Object -Unique)) -join ' ; ')). Solution : côté serveur, vérifier les limites de temps des sessions (stratégie « Limites de temps des sessions ») et qu'un même compte n'est pas ouvert sur deux postes")
        }
        $con = @($sessions | Where-Object Kind -eq 'Connexion')
        if ($con.Count) {
            $last = ($con | Sort-Object Time -Descending)[0]
            $reach = if ($last.Server) { $h = ($last.Server -split ':')[0]; if (Test-TcpPort $h 3389 2500) { "$h répond maintenant sur le port 3389" } elseif (Test-TcpPort $h 443 2500) { "$h répond sur le port 443 (passerelle Bureau à distance)" } else { "$h ne répond pas maintenant (ports 3389 et 443)" } }
            & $add 'Cause : connexion impossible' 'err' ("Raison : $($con.Count) échec(s), dernier le $('{0:dd/MM à HH:mm}' -f $last.Time) : $($last.Text)$(if ($reach) { " · test : $reach" }). Solution : vérifier que le serveur est allumé, que le VPN est connecté et que le nom du serveur est correct (thème Réseau : DNS, VPN)")
        }
        $sec = @($sessions | Where-Object Kind -eq 'Sécurité')
        if ($sec.Count) { & $add 'Cause : erreurs de sécurité ou de licence' 'warn' ("Raison : $($sec.Count) fois : $((($sec | ForEach-Object Text | Sort-Object -Unique)) -join ' ; '). Solution : vérifier l'heure du PC (thème Réseau) et les licences du serveur Bureau à distance") }
        $other = @($sessions | Where-Object Kind -eq 'Autre')
        if ($other.Count) { & $add 'Déconnexions à raison non documentée' 'warn' ("Raison : codes Windows $((($other | ForEach-Object Code | Sort-Object -Unique)) -join ', ') ($($other.Count) fois, dernière le $('{0:dd/MM à HH:mm}' -f ($other | Sort-Object Time -Descending)[0].Time)), sans signification publiée par Microsoft. Solution : si le client les remarque, lancer la Surveillance du réseau avec le serveur comme cible au moment où elles se produisent") }
        if (-not ($net.Count + $srv.Count + $con.Count + $sec.Count + $other.Count)) { & $add 'Diagnostic Bureau à distance (client)' 'ok' 'Aucune déconnexion anormale : les sessions ont été fermées par l''utilisateur' }
    }

    # Ce PC comme poste du bureau : sessions reçues et raisons de leur déconnexion (journal du gestionnaire de sessions).
    $host40 = @(Get-DiagEvents 'Microsoft-Windows-TerminalServices-LocalSessionManager/Operational' -Id 40 -Days 60)
    if ($host40.Count) {
        $hostCodes = @{ 0 = 'Réseau', 'déconnexion sans raison précise (souvent une coupure réseau côté client)'; 5 = 'Serveur', 'connexion remplacée par une autre (même compte ouvert depuis un autre poste)'
                        11 = 'Utilisateur', 'déconnexion demandée par l''utilisateur'; 12 = 'Utilisateur', 'fermeture de session'; 3 = 'Serveur', 'délai d''inactivité ou limite de session atteint' }
        $hs = @(foreach ($e in $host40) { $c = $hostCodes[[int]"$($e.Properties[1].Value)"]; [pscustomobject]@{ Time = $e.TimeCreated; Kind = $(if ($c) { $c[0] } else { 'Autre' }); Text = $(if ($c) { $c[1] } else { "raison n° $($e.Properties[1].Value)" }) } })
        $bad = @($hs | Where-Object { $_.Kind -ne 'Utilisateur' })
        & $add 'Sessions reçues (ce PC comme poste du bureau)' $(if ($bad.Count -ge 3) { 'warn' } else { 'ok' }) (
            "$($hs.Count) déconnexion(s) en 60 jours$(if ($bad.Count) { " dont $($bad.Count) anormale(s) : $((($bad | Group-Object Text | ForEach-Object { "$($_.Count) × $($_.Name)" })) -join ' · ') · Solution : $(if ($bad | Where-Object Text -like '*remplacée*') { 'chaque utilisateur doit ouvrir sa propre session ; ' })pour les coupures, Surveillance du réseau depuis le poste du client" } else { ' : toutes demandées par l''utilisateur' })")
    }
    , $rows
}

function Get-DiagOffice {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $consent = 'SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore'
    # Accès refusé par : une stratégie (non corrigeable ici), le poste, le compte, ou les applications de bureau (Teams, Zoom…).
    $blocked = {
        param($Cap, $Policy)
        if ((Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' -ErrorAction SilentlyContinue).$Policy -eq 2) { return 'par une stratégie' }
        if ((Get-ItemProperty "HKLM:\$consent\$Cap" -ErrorAction SilentlyContinue).Value -eq 'Deny') { return 'pour tout le poste' }
        if ((Get-ItemProperty "HKCU:\$consent\$Cap" -ErrorAction SilentlyContinue).Value -eq 'Deny') { return "pour le compte $env:USERNAME" }
        if ((Get-ItemProperty "HKCU:\$consent\$Cap\NonPackaged" -ErrorAction SilentlyContinue).Value -eq 'Deny') { return 'pour les applications de bureau (Teams, Zoom…)' }
    }
    $mmd = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio'
    $endpoints = {
        param($Kind)
        @(Get-ChildItem "$mmd\$Kind" -ErrorAction SilentlyContinue | Where-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DeviceState -eq 1 } |
            ForEach-Object { (Get-ItemProperty (Join-Path $_.PSPath 'Properties') -ErrorAction SilentlyContinue).'{a45c254e-df1c-4efd-8020-67d146a850e0},2' })
    }

    $cams = @(Get-PnpDevice -Class Camera, Image -PresentOnly -ErrorAction SilentlyContinue | Where-Object Status -eq 'OK')
    $why = & $blocked 'webcam' 'LetAppsAccessCamera'
    if (-not $cams.Count) { & $add 'Caméra' 'warn' "Aucune caméra détectée : débranchée, désactivée dans le BIOS ou par l'obturateur / touche de confidentialité du clavier" }
    elseif ($why) { & $add 'Caméra' 'err' "Accès bloqué $why · $(($cams | ForEach-Object FriendlyName) -join ', ')" $(if ($why -notlike '*stratégie*') { 'CamAllow' }) }
    else { & $add 'Caméra' 'ok' (($cams | ForEach-Object FriendlyName) -join ', ') }

    $mics = @(& $endpoints 'Capture')
    $outs = @(& $endpoints 'Render')
    $why = & $blocked 'microphone' 'LetAppsAccessMicrophone'
    $audio = Get-Service Audiosrv -ErrorAction SilentlyContinue
    if ("$($audio.Status)" -ne 'Running') { & $add 'Son et micro' 'err' 'Service audio de Windows arrêté : plus aucun son ni micro' 'Audiosrv' }
    elseif (-not $mics.Count) { & $add 'Son et micro' 'warn' "Aucun micro actif · sorties : $($outs -join ', ')" }
    elseif ($why) { & $add 'Son et micro' 'err' "Micro bloqué $why · micros : $($mics -join ', ')" $(if ($why -notlike '*stratégie*') { 'MicAllow' }) }
    elseif (-not $outs.Count) { & $add 'Son et micro' 'err' 'Aucune sortie audio active (haut-parleurs, casque)' 'Audiosrv' }
    else { & $add 'Son et micro' 'ok' "Micros : $($mics -join ', ') · sorties : $($outs -join ', ')" }

    # Outlook : fichiers de données du compte (au-delà de 50 Go, Outlook refuse d'écrire) et compléments désactivés.
    $data = @(Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\Outlook') -Filter *.ost -File -ErrorAction SilentlyContinue) +
            @(Get-ChildItem ([Environment]::GetFolderPath('MyDocuments')) -Filter *.pst -File -Recurse -Depth 2 -ErrorAction SilentlyContinue)
    $off = @(foreach ($root in 'HKCU:\Software\Microsoft\Office\Outlook\Addins', 'HKLM:\SOFTWARE\Microsoft\Office\Outlook\Addins') {
        Get-ChildItem $root -ErrorAction SilentlyContinue | ForEach-Object { $p = Get-ItemProperty $_.PSPath; if ($p.LoadBehavior -eq 2) { if ($p.FriendlyName) { $p.FriendlyName } else { $_.PSChildName } } }
    })
    if ($data.Count) {
        $big = $data | Sort-Object Length -Descending | Select-Object -First 1
        $gb = $big.Length / 1GB
        & $add 'Outlook' $(if ($gb -gt 45) { 'err' } elseif ($gb -gt 30 -or $off.Count) { 'warn' } else { 'ok' }) (
            '{0} fichier(s) de données, le plus gros {1} : {2:N1} Go{3}{4}' -f $data.Count, $big.Name, $gb, $(if ($gb -gt 30) { ' · proche de la limite de 50 Go : archiver ou réduire la période hors connexion' }), $(if ($off.Count) { " · compléments désactivés : $($off -join ', ')" }))
    }
    elseif ($off.Count) { & $add 'Outlook' 'warn' "Compléments désactivés : $($off -join ', ')" }
    else { & $add 'Outlook' 'ok' "Aucun fichier de données Outlook pour le compte $env:USERNAME" }

    $c2r = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
    if ($c2r) {
        $who = @(Get-ItemProperty 'HKCU:\Software\Microsoft\Office\16.0\Common\Identity\Identities\*' -ErrorAction SilentlyContinue | ForEach-Object EmailAddress | Where-Object { $_ } | Sort-Object -Unique)
        & $add 'Microsoft 365' $(if ($who.Count) { 'ok' } else { 'warn' }) (
            "$($c2r.ProductReleaseIds) · version $($c2r.VersionToReport) · $(if ($who.Count) { "compte : $($who -join ', ')" } else { "aucun compte connecté pour $env:USERNAME : Office demandera l'activation à l'ouverture" }) · réparation rapide si une application plante ou ne s'ouvre plus") 'OfficeRepair'
        # Profils Outlook : plusieurs profils, ou nouvel Outlook activé à la place du classique.
        $profiles = @(Get-ChildItem 'HKCU:\Software\Microsoft\Office\16.0\Outlook\Profiles' -ErrorAction SilentlyContinue | ForEach-Object PSChildName)
        if ($profiles.Count) {
            $defProfile = (Get-ItemProperty 'HKCU:\Software\Microsoft\Office\16.0\Outlook' -ErrorAction SilentlyContinue).DefaultProfile
            $newOutlook = (Get-ItemProperty 'HKCU:\Software\Microsoft\Office\16.0\Outlook\Preferences' -ErrorAction SilentlyContinue).UseNewOutlook -eq 1
            & $add 'Profils Outlook' $(if ($profiles.Count -gt 1) { 'warn' } else { 'ok' }) (
                "$($profiles -join ', ') · par défaut : $(if ($defProfile) { $defProfile } else { '?' })$(if ($profiles.Count -gt 1) { ' · plusieurs profils : vérifier qu''Outlook ouvre le bon (Panneau de configuration > Courrier)' })$(if ($newOutlook) { ' · nouvel Outlook activé à la place du classique' })")
        }
        # Licence : reçue avec le compte (fichiers de licence du compte), activation partagée (serveur RDS), sinon mode réduit.
        $lic = @(Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\Office\Licenses') -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        $shared = "$($c2r.SharedComputerLicensing)" -eq '1'
        if ($shared) { & $add 'Licence Microsoft 365' 'ok' 'Activation partagée (serveur Bureau à distance) : licence prise à chaque connexion avec le compte de l''utilisateur' }
        elseif ($lic.Count -and $who.Count) { & $add 'Licence Microsoft 365' 'ok' ('Licence reçue pour {0} · mise à jour le {1:dd/MM/yyyy}' -f ($who -join ', '), $lic[0].LastWriteTime) }
        elseif ($who.Count) { & $add 'Licence Microsoft 365' 'warn' "Compte $($who -join ', ') connecté, mais aucune licence reçue : abonnement sans les applications Office (licence à attribuer dans le centre d'administration Microsoft 365), ou Office en mode réduit" }
        else { & $add 'Licence Microsoft 365' 'warn' 'Aucune licence pour ce compte : Office passera en mode réduit (lecture seule) · se connecter dans Word › Fichier › Compte avec le compte du client' }

        # Outlook et Microsoft 365 : découverte automatique de la boîte (DNS du domaine), serveur joignable, authentification moderne.
        $mail = @($who | Where-Object { $_ -match '@' })
        if ($mail.Count) {
            $domain = ($mail[0] -split '@')[1]
            $ad = try { (Resolve-DnsName "autodiscover.$domain" -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object { $_.Type -eq 'CNAME' } | Select-Object -First 1).NameHost } catch { $null }
            $o365 = Test-TcpPort 'outlook.office365.com' 443 3000
            $idk = Get-ItemProperty 'HKCU:\Software\Microsoft\Office\16.0\Common\Identity' -ErrorAction SilentlyContinue
            $modernOff = $idk.EnableADAL -eq 0 -or $idk.DisableADALatopWAMOverride -eq 1 -or $idk.DisableAADWAM -eq 1
            $parts = @(); $state = 'ok'
            if ($ad -match 'outlook\.com') { $parts += "autodiscover.$domain → $ad (Microsoft 365)" }
            elseif ($ad) { $state = 'warn'; $parts += "autodiscover.$domain → $ad : la découverte automatique ne mène pas à Microsoft 365 (boîte hébergée ailleurs ? sinon enregistrement DNS à corriger chez l'hébergeur du domaine)" }
            else { $parts += "pas d'enregistrement autodiscover.$domain : sans effet pour un Outlook récent (il cherche d'abord chez Microsoft 365) ; à ajouter chez l'hébergeur du domaine (CNAME vers autodiscover.outlook.com) si un téléphone ou un autre logiciel de messagerie ne trouve pas la boîte" }
            $parts += if ($o365) { 'serveur Exchange Online joignable' } else { 'outlook.office365.com injoignable (port 443) : pare-feu ou proxy' }
            if (-not $o365) { $state = 'err' }
            if ($modernOff) { $state = 'warn'; $parts += 'authentification moderne désactivée par le registre : demandes de mot de passe en boucle (valeurs EnableADAL / DisableAADWAM à retirer)' }
            & $add 'Outlook et Microsoft 365' $state ($parts -join ' · ') $(if ($state -ne 'ok') { 'OutlookProfile' })
        }
    }
    else { & $add 'Microsoft 365' 'ok' 'Non installé (Click-to-Run)' }

    # Extensions de Chrome et Edge du compte : une extension inconnue peut afficher des publicités ou détourner les recherches.
    $ext = @($(foreach ($b in @(@('Chrome', (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data')), @('Edge', (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data')))) {
        foreach ($pd in Get-ChildItem -LiteralPath $b[1] -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' }) {
            foreach ($e in Get-ChildItem -LiteralPath (Join-Path $pd.FullName 'Extensions') -Directory -ErrorAction SilentlyContinue) {
                $dir = Get-ChildItem -LiteralPath $e.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
                $j = try { Get-Content -LiteralPath (Join-Path $dir.FullName 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
                if (-not $j) { continue }
                $name = "$($j.name)"
                if ($name -match '^__MSG_(.+)__$') {
                    $key = $Matches[1]
                    foreach ($loc in 'fr', 'en', 'en_US') {
                        $msg = try { Get-Content -LiteralPath (Join-Path $dir.FullName "_locales\$loc\messages.json") -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
                        $prop = if ($msg) { $msg.PSObject.Properties | Where-Object { $_.Name -ieq $key } | Select-Object -First 1 }
                        if ($prop) { $name = $prop.Value.message; break }
                    }
                }
                "$($b[0]) : $name"
            }
        }
    }) | Sort-Object -Unique)
    if ($ext.Count) { & $add 'Extensions des navigateurs' 'ok' ("$($ext.Count) · $(($ext | Select-Object -First 12) -join ' · ')$(if ($ext.Count -gt 12) { ' …' }) · à retirer si le client ne les connaît pas") }

    # Profils des navigateurs : taille et cache (pages qui s'affichent mal, navigateur lent ou qui plante : vider le cache).
    $bsz = foreach ($b in @(@('Chrome', (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data')), @('Edge', (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data')))) {
        if (-not (Test-Path -LiteralPath $b[1])) { continue }
        $cache = 0
        foreach ($pd in Get-ChildItem -LiteralPath $b[1] -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' }) {
            foreach ($c in 'Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage') { $cache += Get-FolderSize (Join-Path $pd.FullName $c) }
        }
        [pscustomobject]@{ N = $b[0]; Total = Get-FolderSize $b[1]; Cache = $cache }
    }
    if (@($bsz).Count) {
        $big = @($bsz | Where-Object { $_.Cache -gt 2GB })
        & $add 'Navigateurs (profils et cache)' $(if ($big.Count) { 'warn' } else { 'ok' }) ((($bsz | ForEach-Object { '{0} : profil {1:N1} Go dont cache {2:N1} Go' -f $_.N, ($_.Total / 1GB), ($_.Cache / 1GB) }) -join ' · ') + ' · vider le cache si des pages s''affichent mal ou si le navigateur est lent (connexions et mots de passe gardés)') 'BrowserCache'
    }

    $od = @(Get-ChildItem 'HKCU:\Software\Microsoft\OneDrive\Accounts' -ErrorAction SilentlyContinue | ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object UserEmail)
    if ($od.Count) {
        $usf = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue
        $synced = @(foreach ($n in @(@('Desktop', 'Bureau'), @('Personal', 'Documents'), @('My Pictures', 'Images'))) {
            $path = [Environment]::ExpandEnvironmentVariables("$($usf.($n[0]))")
            if ($od | Where-Object { $_.UserFolder -and $path -like "$($_.UserFolder)*" }) { $n[1] }
        })
        $running = [bool](Get-Process OneDrive -ErrorAction SilentlyContinue)
        # Fichiers en conflit : OneDrive garde les deux versions, la copie porte le nom du PC (« Devis-PC01.xlsx »).
        $conf = @(foreach ($a in $od) { if ($a.UserFolder -and (Test-Path -LiteralPath $a.UserFolder)) { Get-ChildItem -LiteralPath $a.UserFolder -Recurse -Depth 6 -File -Filter "*-$env:COMPUTERNAME*" -ErrorAction SilentlyContinue | Select-Object -First 200 } })
        & $add 'OneDrive' $(if (-not $running -or $conf.Count) { 'warn' } else { 'ok' }) (
            "$(($od | ForEach-Object UserEmail) -join ', ') · $(if ($synced.Count) { "synchronisés : $($synced -join ', ')" } else { 'Bureau et Documents non synchronisés' }) · $(if ($running) { 'en cours d''exécution' } else { 'arrêté : plus de synchronisation' })$(if ($conf.Count) { " · $($conf.Count) fichier(s) en conflit (copie au nom du PC, ex. $(($conf | Select-Object -First 3 | ForEach-Object Name) -join ', ')) : comparer avec l'original, garder la bonne version, supprimer l'autre" })") $(if (-not $running) { 'OneDriveStart' })
    }
    else { & $add 'OneDrive' 'ok' "Aucun compte OneDrive connecté pour $env:USERNAME" }

    $teams = Join-Path $env:LOCALAPPDATA 'Packages\MSTeams_8wekyb3d8bbwe\LocalCache'
    if (Test-Path -LiteralPath $teams) {
        $mb = (Get-ChildItem -LiteralPath $teams -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB
        & $add 'Teams' 'ok' ('Cache {0:N0} Mo · à vider si Teams ne charge plus, reste sur un écran blanc ou n''affiche pas les messages' -f $mb) 'TeamsCache'
    }
    , $rows
}

