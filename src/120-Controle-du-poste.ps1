#region Contrôle du poste
# Fin des mises à jour de sécurité par version (calendrier Microsoft, à compléter à chaque nouvelle version).
# Famille/Pro ; Entreprise/Éducation ont un an de plus pour les versions « H2 » de Windows 11.
$WindowsSupportEnd = @{
    'Windows 10 22H2' = '2025-10-14'
    '21H2' = '2023-10-10', '2024-10-08'
    '22H2' = '2024-10-08', '2025-10-14'
    '23H2' = '2025-11-11', '2026-11-10'
    '24H2' = '2026-10-13', '2027-10-12'
    '25H2' = '2027-10-12', '2028-10-10'
    '26H2' = '2028-10-10', '2029-10-09'
}
# Version absente de la liste : pour une version « H2 », date estimée selon la règle habituelle de Microsoft
# (2e mardi d'octobre, 2 ans après la sortie pour Famille/Pro, 3 ans pour Entreprise/Éducation).
# Windows Server : fin du support étendu de Microsoft, d'après le numéro de version (2016, 2019, 2022, 2025). Ses
# numéros de version sont ceux de Windows 10 et 11 : à tester avant eux.
function Get-ServerSupportEnd {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $ends = @{ 14393 = '2027-01-12'; 17763 = '2029-01-09'; 20348 = '2031-10-14'; 26100 = '2034-10-10' }
    $b = [int]$cv.CurrentBuild
    [pscustomobject]@{ Label = "$($cv.ProductName)"; End = $(if ($ends.ContainsKey($b)) { [datetime]$ends[$b] }) }
}
function Get-WindowsSupportEnd {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    if ("$($cv.InstallationType)" -like 'Server*') { return Get-ServerSupportEnd }
    $build = [int]$cv.CurrentBuild
    $ver = "$($cv.DisplayVersion)"
    $enterprise = "$($cv.EditionID)" -match 'Enterprise|Education'
    if ($build -lt 22000) {
        $label = "Windows 10 $ver"
        $end = $WindowsSupportEnd[$label]
    }
    else {
        $label = "Windows 11 $ver$(if ($enterprise) { ' Entreprise' })"
        $dates = $WindowsSupportEnd[$ver]
        $end = if ($dates) { @($dates)[[int]($enterprise -and @($dates).Count -gt 1)] }
        if (-not $end -and $ver -match '^(\d{2})H2$') {
            $oct = Get-Date -Year (2000 + [int]$Matches[1] + 2 + [int]$enterprise) -Month 10 -Day 1
            $end = $oct.AddDays((9 - [int]$oct.DayOfWeek) % 7 + 7).ToString('yyyy-MM-dd')   # 2e mardi
            $label += ' (date estimée)'
        }
    }
    [pscustomobject]@{ Label = $label; End = $(if ($end) { [datetime]$end }) }
}

# Antivirus exigé par le catalogue (Réglage;Antivirus;motif, ex. Sophos*) : texte du problème, ou '' si tout va bien
# ou si aucun antivirus précis n'est exigé (cas général : n'importe quel antivirus actif convient).
function Get-ExpectedAntivirusState([string]$Pattern, [string[]]$Known, [string[]]$Active) {
    if (-not $Pattern) { return '' }
    if (@($Active | Where-Object { $_ -like $Pattern }).Count) { return '' }
    $seen = @($Known | Where-Object { $_ -like $Pattern })
    $others = if (@($Active).Count) { " (actif : $((@($Active) | Sort-Object -Unique) -join ', '))" } else { '' }
    if ($seen.Count) { "Antivirus attendu « $($seen[0]) » présent mais désactivé$others" }
    else { "Antivirus attendu « $Pattern » absent du poste$others" }
}

# Comptes locaux : compte Invité actif, autres administrateurs locaux que l'utilisateur (à faire confirmer par le client).
# Entrées : objets Name, Enabled, SID (Get-LocalUser) et noms des administrateurs locaux. PasswordRequired n'est pas
# utilisé : Windows le laisse à Faux sur des comptes qui ont pourtant un mot de passe (faux positifs).
# Administrateurs locaux du poste. Get-LocalGroupMember échoue dès qu'un membre est orphelin ou vient d'Entra ID : la
# liste paraissait vide et le contrôle annonçait « rien d'anormal ». Lecture par ADSI dans ce cas. -Adsi : pour l'autotest.
function Get-LocalAdminNames([switch]$Adsi) {
    if (-not $Adsi) {
        try { return @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | Where-Object PrincipalSource -eq 'Local' | ForEach-Object Name) } catch { }
    }
    $name = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
    $group = [ADSI]"WinNT://$env:COMPUTERNAME/$name,group"
    @($group.Invoke('Members') | ForEach-Object {
        $path = $_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null)
        $class = $_.GetType().InvokeMember('Class', 'GetProperty', $null, $_, $null)
        if ($class -eq 'User' -and $path -match "/$([regex]::Escape($env:COMPUTERNAME))/([^/]+)$") { $Matches[1] }
    })
}

function Get-LocalAccountState($Users, [string[]]$Admins, [string]$Current) {
    $on = @($Users | Where-Object Enabled)
    $guest = @($on | Where-Object { $_.SID -like 'S-1-5-*-501' -or $_.Name -match '^(Invité|Guest)$' })
    $others = @($Admins | ForEach-Object { ($_ -split '\\')[-1] } | Where-Object { $_ -and $_ -ne $Current -and $_ -notmatch '^(Administrateur|Administrator)$' } | Sort-Object -Unique)
    $parts = @()
    if ($guest.Count) { $parts += 'compte Invité activé' }
    if ($others.Count) { $parts += "autres administrateurs : $($others -join ', ')" }
    $state = if ($guest.Count) { 'err' } elseif ($parts.Count) { 'warn' } else { 'ok' }
    @{ State = $state; Detail = $(if ($parts.Count) { $parts -join ' · ' } else { "$($on.Count) compte(s) local(aux) actif(s), rien d'anormal" }) }
}

# Pilotes trop vieux (carte graphique, réseau, son) : fournis par le fabricant, datés de plus de $Years ans. Seuls les
# périphériques physiques comptent (PCI, USB, audio HD) : les pilotes virtuels (Steam, VPN, machines virtuelles) sont écartés.
function Get-OldDrivers($Drivers, [int]$Years = 5, [datetime]$Now = (Get-Date)) {
    @($Drivers | Where-Object { $_.DriverDate -and $_.DeviceName -and "$($_.DriverProviderName)" -notmatch '^Microsoft' -and
        (-not $_.DeviceID -or "$($_.DeviceID)" -match '^(PCI|USB|HDAUDIO|INTELAUDIO|DISPLAY)\\') -and ($Now - [datetime]$_.DriverDate).TotalDays -gt 365.25 * $Years } |
        Sort-Object DriverDate | ForEach-Object { '{0} ({1:yyyy})' -f "$($_.DeviceName)".Trim(), [datetime]$_.DriverDate } | Select-Object -Unique)
}

# Ligne « Pilotes anciens » : à vérifier, sauf si « Installer les pilotes » a été lancé depuis moins de $Days jours
# (Windows Update n'a alors rien de plus récent : le pilote reste celui du constructeur, rien à faire sans panne).
function Get-OldDriverRow([string[]]$Old, $CheckedOn, [datetime]$Now = (Get-Date), [int]$Days = 90) {
    $list = "$($Old.Count) pilote(s) de plus de 5 ans : $(($Old | Select-Object -First 3) -join ', ')$(if ($Old.Count -gt 3) { '…' })"
    if ($CheckedOn -and ($Now - [datetime]$CheckedOn).TotalDays -le $Days) {
        return @{ State = 'ok'; Detail = "$list · Windows Update n'a rien de plus récent (vérifié le $('{0:dd/MM/yyyy}' -f [datetime]$CheckedOn))"
                  Solution = 'rien à faire si le matériel fonctionne ; en cas de panne seulement, prendre le pilote sur le site du constructeur (« Mises à jour du constructeur »)'; Fix = $null }
    }
    @{ State = 'warn'; Detail = $list; Fix = 'DriverUpdate'
       Solution = 'bouton : installe les pilotes plus récents proposés par Windows Update ; s''il n''y en a pas, le point passe à « OK » (le pilote est le dernier publié par Windows Update)' }
}

# Vérifications de fin de préparation. State : ok / warn (à vérifier) / err.
function Get-PosteChecks($LastRun) {
    $checks = New-Object System.Collections.ArrayList
    # Solution connue et correction en un clic ($DiagFixes) : affichées seulement pour un point à vérifier ou en erreur.
    $add = { param($Label, $State, $Detail, $Solution, $Fix)
        $o = [pscustomobject]@{ Label = $Label; State = $State; Detail = "$Detail" }
        if ($State -ne 'ok' -and $Solution) { $o | Add-Member NoteProperty Solution "$Solution" }
        if ($State -ne 'ok' -and $Fix) { $o | Add-Member NoteProperty Fix "$Fix" }
        [void]$checks.Add($o) }
    # Périphérique en erreur : cause et solution selon son nom, sinon selon le code d'erreur de Windows.
    $devHint = {
        param($Name, $Code)
        switch -Regex ($Name) {
            'UCSI|UCM'                         { return "contrôleur USB-C (UCSI) : se corrige le plus souvent par la mise à jour du BIOS et des pilotes du constructeur (« Mises à jour du constructeur »), puis un redémarrage ; sinon Gestionnaire de périphériques › désinstaller l'appareil › redémarrer" }
            'Bluetooth'                        { return 'Bluetooth : pilote du constructeur (« Mises à jour du constructeur »), et vérifier que le Bluetooth n''est pas désactivé dans le BIOS' }
            'Wi-?Fi|Wireless|WLAN|802\.11'     { return 'carte Wi-Fi : pilote du constructeur (« Mises à jour du constructeur ») ; si le problème persiste, Diagnostic › Réseau' }
            'Management Engine|MEI|Intel\(R\) Management' { return 'Intel ME : pilote « chipset » du constructeur (« Mises à jour du constructeur »)' }
            'SM ?Bus|PCI (Simple Communications|Data Acquisition|Memory)|inconnu|Unknown' { return 'pilote du chipset absent : « Mises à jour du constructeur », sinon le pack chipset du site du constructeur' }
            'Cam|Webcam'                       { return 'caméra : pilote du constructeur, et vérifier le bouton ou la touche qui coupe la caméra' }
            'Audio|Son|Sound'                  { return 'audio : pilote du constructeur (« Mises à jour du constructeur ») puis redémarrer' }
        }
        switch ([int]$Code) {
            { $_ -in 1, 28 } { return 'pilote non installé : « Mises à jour du constructeur », sinon pilote du site du constructeur (ID matériel dans le Gestionnaire de périphériques)' }
            10               { return 'le périphérique ne démarre pas : mettre à jour son pilote, sinon le désinstaller dans le Gestionnaire de périphériques et redémarrer' }
            43               { return 'Windows a arrêté le périphérique (il signale un problème) : redémarrer, mettre à jour BIOS et pilotes ; s''il revient, matériel à vérifier' }
        }
        '« Mises à jour du constructeur », puis redémarrer ; sinon relancer la détection des périphériques'
    }

    $lic = @(Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -Property Name, LicenseStatus -ErrorAction SilentlyContinue)
    if ($lic | Where-Object LicenseStatus -eq 1) { & $add 'Activation de Windows' 'ok' 'Windows est activé' }
    elseif ($lic.Count) { & $add 'Activation de Windows' 'err' "Windows n'est pas activé (état $($lic[0].LicenseStatus))" 'vérifier la connexion Internet puis réessayer ; PC de marque : la clé est dans le BIOS (Paramètres › Système › Activation › Résoudre les problèmes)' 'ActivationTry' }
    else { & $add 'Activation de Windows' 'err' 'Aucune clé de produit installée' 'saisir la clé du client dans Paramètres › Système › Activation (PC de marque : réessayer, la clé du BIOS est lue)' 'ActivationTry' }

    # productState : 2e octet = activé (1x), 3e octet = signatures (00 = à jour).
    # N'importe quel antivirus actif et à jour suffit ; Réglage;Antivirus;motif (catalogue du client) en exige un précis.
    $av = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue)
    $on = @($av | Where-Object { (($_.productState -shr 12) -band 0xF) -eq 1 })
    $want = Get-ExpectedAntivirusState $ExpectedAntivirus @($av | ForEach-Object displayName) @($on | ForEach-Object displayName)
    if ($want) { & $add 'Antivirus' 'err' $want 'installer ou réactiver l''antivirus prévu pour ce client (réglage « Antivirus » du catalogue)' }
    elseif ($on.Count) {
        $names = ($on | ForEach-Object displayName | Sort-Object -Unique) -join ', '
        if ($on | Where-Object { (($_.productState -shr 4) -band 0xF) -ne 0 }) {
            if ($names -match 'Defender') { & $add 'Antivirus' 'warn' "$names : signatures pas à jour" 'mettre à jour les signatures (connexion Internet nécessaire)' 'DefenderUpdate' }
            else { & $add 'Antivirus' 'warn' "$names : signatures pas à jour" "ouvrir $names et lancer sa mise à jour (connexion Internet nécessaire)" }
        }
        else { & $add 'Antivirus' 'ok' "$names : actif et à jour" }
    }
    elseif ($av.Count) { & $add 'Antivirus' 'err' "$(($av | ForEach-Object displayName) -join ', ') : désactivé" 'réactiver la protection en temps réel, ou installer l''antivirus de l''agence' }
    else { & $add 'Antivirus' 'err' 'Aucun antivirus détecté' 'installer l''antivirus de l''agence, ou réactiver Microsoft Defender (Sécurité Windows)' }

    # Code 22 = périphérique désactivé volontairement : ignoré.
    $bad = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0 AND ConfigManagerErrorCode <> 22' -Property Name, ConfigManagerErrorCode -ErrorAction SilentlyContinue)
    if ($bad.Count) {
        $names = @($bad | Select-Object -First 3 | ForEach-Object { if ($_.Name) { $_.Name } else { 'Périphérique inconnu' } }) -join ', '
        if ($bad.Count -gt 3) { $names += '…' }
        $hints = @($bad | Select-Object -First 3 | ForEach-Object { & $devHint "$($_.Name)" $_.ConfigManagerErrorCode } | Select-Object -Unique)
        & $add 'Pilotes' 'err' "$($bad.Count) périphérique(s) en erreur : $names" ($hints -join ' · ') 'PnpRescan'
    }
    else { & $add 'Pilotes' 'ok' 'Aucun périphérique en erreur' }

    $drv = @(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY' OR DeviceClass='NET' OR DeviceClass='MEDIA'" -Property DeviceName, DriverDate, DriverProviderName, DeviceID -ErrorAction SilentlyContinue)
    $old = @(Get-OldDrivers $drv)
    if ($old.Count) { $o = Get-OldDriverRow $old $DriverChecked; & $add 'Pilotes anciens' $o.State $o.Detail $o.Solution $o.Fix }
    elseif ($drv.Count) { & $add 'Pilotes anciens' 'ok' 'Pilotes graphique, réseau et son récents' }

    try {
        $users = @(Get-LocalUser -ErrorAction Stop)
        $admins = @(Get-LocalAdminNames)
        $acc = Get-LocalAccountState $users $admins $env:USERNAME
        & $add 'Comptes locaux' $acc.State $acc.Detail 'désactiver le compte Invité, et faire confirmer au client chaque administrateur (Gestion de l''ordinateur › Utilisateurs et groupes locaux)'
    }
    catch { & $add 'Comptes locaux' 'ok' 'Lecture des comptes locaux impossible sur ce poste' }

    # Correctifs du système (cumulatives, sécurité, .NET) : les signatures Defender, quotidiennes, ne comptent pas.
    $last = Get-HotFix -ErrorAction SilentlyContinue | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($last) {
        $days = ((Get-Date).Date - $last.InstalledOn.Date).Days
        & $add 'Mises à jour Windows' $(if ($days -gt 60) { 'err' } elseif ($days -gt 35) { 'warn' } else { 'ok' }) ('Dernier correctif {0} installé le {1:dd/MM/yyyy} (il y a {2} jour(s))' -f $last.HotFixID, $last.InstalledOn, $days) 'lancer « Installer les mises à jour Windows » ; si elles échouent encore, Diagnostic › Réinitialiser Windows Update' 'WuOpen'
    }
    else { & $add 'Mises à jour Windows' 'err' 'Aucun correctif Windows installé' 'lancer « Installer les mises à jour Windows »' 'WuOpen' }

    $support = Get-WindowsSupportEnd
    if ($support.End) {
        $left = ($support.End.Date - (Get-Date).Date).Days
        $state = if ($left -lt 0) { 'err' } elseif ($left -lt 90) { 'warn' } else { 'ok' }
        $detail = if ($left -lt 0) { '{0} : plus de mises à jour de sécurité depuis le {1:dd/MM/yyyy}' -f $support.Label, $support.End }
                  else { '{0} : supportée jusqu''au {1:dd/MM/yyyy}' -f $support.Label, $support.End }
        & $add 'Version de Windows' $state $detail $(if ($support.Label -match 'Server') { 'planifier la migration vers une version supportée de Windows Server (2022 ou 2025) avec le client' } else { 'mettre à niveau vers une version supportée (Windows Update ou Assistant d''installation de Windows 11), après avoir vérifié que le PC est compatible' })
    }
    else { & $add 'Version de Windows' 'warn' "$($support.Label) : date de fin de support inconnue, à vérifier" 'vérifier la date de fin de support de cette version sur le site de Microsoft (cycle de vie de Windows), et mettre à niveau si elle est dépassée' 'WuOpen' }

    $cn = 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName'
    $pendingName = (Get-ItemProperty "$cn\ComputerName" -ErrorAction SilentlyContinue).ComputerName
    $renamed = $pendingName -and $pendingName -ne (Get-ItemProperty "$cn\ActiveComputerName" -ErrorAction SilentlyContinue).ComputerName
    $reboot = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $reboot += 'Windows Update' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $reboot += 'composants Windows' }
    if ($renamed) { $reboot += 'nouveau nom du PC' }
    if ($reboot.Count) {
        # Ce qui attend, et depuis quand : sans cela, une nouvelle mise à jour passe pour un redémarrage qui n'a servi à rien.
        $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
        $asked = @(if ($boot) { Get-WinEvent -FilterHashtable @{ LogName = 'Setup'; Id = 4; StartTime = $boot } -MaxEvents 40 -ErrorAction SilentlyContinue })
        $kb = @($asked | ForEach-Object { if ("$($_.Properties[0].Value)" -match 'KB\d+') { $Matches[0] } } | Sort-Object -Unique)
        $why = if ($asked.Count) { ' · demandé le {0:dd/MM à HH:mm}{1}, après le démarrage du {2:dd/MM à HH:mm}' -f $asked[0].TimeCreated, $(if ($kb.Count) { " par $($kb -join ', ')" }), $boot }
               elseif ($boot) { ' · dernier démarrage le {0:dd/MM à HH:mm}' -f $boot }
        & $add 'Redémarrage' 'warn' "En attente : $($reboot -join ', ')$why" 'redémarrer (Démarrer › Redémarrer) pour terminer les installations, puis relancer le contrôle' 'Reboot'
    }
    else { & $add 'Redémarrage' 'ok' 'Aucun redémarrage en attente' }

    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
    if ($disk.Size) {
        $pct = 100 * $disk.FreeSpace / $disk.Size
        & $add 'Espace disque C:' $(if ($pct -lt 10) { 'err' } elseif ($pct -lt 20) { 'warn' } else { 'ok' }) ('{0:N0} Go libres sur {1:N0} Go ({2:N0} %)' -f ($disk.FreeSpace / 1GB), ($disk.Size / 1GB), $pct) '« Nettoyer les fichiers temporaires », vider la Corbeille et les Téléchargements, puis Paramètres › Stockage (applications et fichiers volumineux)' 'StorageOpen'
    }

    # Matériel. Disques internes : état SMART vu par Windows ; usure lisible seulement en administrateur.
    $rank = @{ ok = 0; warn = 1; err = 2 }
    $pd = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { "$($_.BusType)" -notin 'USB', 'SD', 'MMC', 'Virtual', 'File Backed Virtual' })
    if ($pd.Count) {
        $w = @{ State = 'ok' }
        $parts = foreach ($d in $pd) {
            $kind = if ("$($d.MediaType)" -eq 'SSD' -or "$($d.BusType)" -eq 'NVMe') { 'SSD' } elseif ("$($d.MediaType)" -eq 'HDD') { 'disque dur' } else { 'disque' }
            $st, $txt = switch ("$($d.HealthStatus)") {
                'Healthy'   { 'ok', 'sain' }
                'Warning'   { 'warn', 'alerte SMART' }
                'Unhealthy' { 'err', 'défaillant, à remplacer' }
                default     { 'warn', 'état inconnu' }
            }
            $wear = if ($IsAdmin) { ($d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue).Wear }
            if ($wear) {
                $txt += " (usure $wear %)"
                $ws = if ($wear -ge 90) { 'err' } elseif ($wear -ge 70) { 'warn' } else { 'ok' }
                if ($rank[$ws] -gt $rank[$st]) { $st = $ws }
            }
            if ($rank[$st] -gt $rank[$w.State]) { $w.State = $st }
            '{0} {1:N0} Go : {2}' -f $kind, ($d.Size / 1GB), $txt
        }
        $sol = if (($parts -join ' ') -match 'défaillant|alerte SMART|usure') { 'sauvegarder les données du client sans attendre, puis proposer le remplacement du disque' }
               else { 'état illisible : relancer le contrôle en administrateur, ou vérifier avec l''outil du fabricant du disque' }
        & $add 'Disques' $w.State ($parts -join ' · ') $sol
    }

    $mem = @(Get-CimInstance Win32_PhysicalMemory -Property Capacity -ErrorAction SilentlyContinue | Where-Object Capacity)
    $total = if ($mem.Count) { ($mem | Measure-Object Capacity -Sum).Sum } else { (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).TotalPhysicalMemory }
    if ($total) {
        $gb = [math]::Round($total / 1GB)
        $detail = "$gb Go"
        if ($mem.Count) { $detail += ' (' + (($mem | Group-Object Capacity | ForEach-Object { '{0} × {1:N0} Go' -f $_.Count, ($_.Name / 1GB) }) -join ' + ') + ')' }
        & $add 'Mémoire' $(if ($gb -lt 4) { 'err' } elseif ($gb -lt 8) { 'warn' } else { 'ok' }) $detail 'proposer une extension de mémoire (8 Go au moins pour Windows 11 et Microsoft 365), si le PC le permet'
    }

    # Batterie : capacité actuelle comparée à celle d'origine, d'après le rapport powercfg (lisible sans droits).
    if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) {
        $xml = Join-Path ([IO.Path]::GetTempPath()) "XPhare_batterie_$PID.xml"
        powercfg.exe /batteryreport /xml /output $xml | Out-Null
        $report = try { [xml][IO.File]::ReadAllText($xml) } catch { $null }
        try { [IO.File]::Delete($xml) } catch {}
        $bats = @($report.BatteryReport.Batteries.Battery | Where-Object { [double]$_.DesignCapacity -gt 0 })
        if ($bats.Count) {
            $w = @{ State = 'ok' }
            $parts = foreach ($b in $bats) {
                $pct = 100 * [double]$b.FullChargeCapacity / [double]$b.DesignCapacity
                $st = if ($pct -lt 50) { 'err' } elseif ($pct -lt 70) { 'warn' } else { 'ok' }
                if ($rank[$st] -gt $rank[$w.State]) { $w.State = $st }
                $t = '{0:N0} % de la capacité d''origine ({1:N0} / {2:N0} mWh)' -f [math]::Min($pct, 100), [double]$b.FullChargeCapacity, [double]$b.DesignCapacity
                if ("$($b.CycleCount)" -match '^\d+$' -and [int]$b.CycleCount -gt 0) { $t += " · $($b.CycleCount) cycle(s)" }
                $t
            }
            & $add 'Batterie' $w.State ($parts -join ' · ') 'batterie usée : prévenir le client et proposer son remplacement (autonomie réduite)'
        }
        else { & $add 'Batterie' 'warn' 'Capacité illisible (rapport powercfg vide)' 'relancer le contrôle en administrateur, ou lire l''état de la batterie avec l''outil du constructeur (Dell, HP, Lenovo…)' }
    }

    # BIOS : au-delà de 3 ans, une version plus récente existe souvent (mises à jour du constructeur).
    $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    if ($bios.ReleaseDate) {
        $years = ((Get-Date) - $bios.ReleaseDate).TotalDays / 365.25
        $detail = 'Version {0} du {1:dd/MM/yyyy}' -f "$($bios.SMBIOSBIOSVersion)".Trim(), $bios.ReleaseDate
        if ($years -ge 3) { & $add 'BIOS' 'warn' ('{0}, il y a {1:N0} ans : chercher une mise à jour du constructeur' -f $detail, [math]::Floor($years)) 'lancer « Mises à jour du constructeur » (BIOS compris), sur secteur' }
        else { & $add 'BIOS' 'ok' $detail }
    }

    # Serveur : BitLocker rarement utilisé (salle fermée, démarrage sans saisie) : signalé, sans alerte.
    $bl = Get-BitLockerState
    $srv = "$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).InstallationType)" -like 'Server*'
    & $add 'BitLocker' $(if ($bl -like 'Activé*' -or $srv) { 'ok' } else { 'warn' }) $bl 'activer BitLocker et sauvegarder la clé de récupération (Entra ID, Active Directory ou imprimée pour le client) avant de rendre le poste' 'BitLockerOpen'

    $name = if ($pendingName) { $pendingName } else { $env:COMPUTERNAME }
    if ($name -match '^(DESKTOP|LAPTOP|WIN|PC)-[A-Z0-9]{6,}$') { & $add 'Nom du PC' 'warn' "$name : nom par défaut de Windows" 'renommer le poste selon la règle du client (tuile « Renommer le PC », Configuration Windows)' }
    else { & $add 'Nom du PC' 'ok' $(if ($renamed) { "$name (après redémarrage)" } else { $name }) }

    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $dom = if ($cs.PartOfDomain) { "Domaine $($cs.Domain)" }
           elseif (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\CloudDomainJoin\JoinInfo\*') { 'Entra ID (Azure AD)' }
           else { "Groupe de travail $($cs.Workgroup)" }
    & $add 'Domaine' 'ok' $dom

    if ($LastRun) {
        if ($LastRun.Failed.Count) { & $add 'Dernier lancement du panier' 'err' "$($LastRun.Failed.Count) erreur(s) : $($LastRun.Failed -join ', ')" 'voir le bilan du panier en haut de cette page (raison et solution de chaque erreur), puis « Relancer les erreurs »' }
        else { & $add 'Dernier lancement du panier' 'ok' "$($LastRun.Count) élément(s) sans erreur" }
    }
    $checks   # points renvoyés un à un : @(Get-PosteChecks …) donne la liste
}

# Ligne de résultat. Fix (diagnostic) : bouton de correction à droite, qui relance ensuite l'analyse du thème.
# -NoFix : pas de bouton à droite (ligne regroupée : ses boutons sont ajoutés dessous, un par correction).
function New-CheckRow($Check, [string]$Theme, [switch]$NoFix) {
    $style = @{
        ok   = 'E73E', '#3FB950', '#16301D', 'OK'
        warn = 'E7BA', '#E3A008', '#3A2C0A', 'À VÉRIFIER'
        err  = 'E711', '#FF6A60', '#3A1212', 'ERREUR'
    }
    $state = if ($Check.State -in 'ok', 'warn', 'err') { $Check.State } else { 'warn' }
    $style = $style[$state]
    $row = New-FromTemplate "Check$state" { @"
<Border Margin="0,0,12,8" Padding="14,10" CornerRadius="8" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <Border Name="IconBox" Width="30" Height="30" CornerRadius="15" Background="$($style[2])" Margin="0,0,14,0">
      <TextBlock Name="IconText" Text="&#x$($style[0]);" FontFamily="$IconFont" FontSize="12" Foreground="$($style[1])" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" VerticalAlignment="Center">
      <TextBlock Name="LabelText" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6" TextWrapping="Wrap"/>
      <TextBlock Name="DetailText" FontFamily="Consolas" FontSize="11" Foreground="#8A8A94" Margin="0,3,0,0" TextWrapping="Wrap"/>
      <TextBlock Name="SolText" FontSize="11.5" Foreground="#D8D8DE" Margin="0,5,0,0" TextWrapping="Wrap" Visibility="Collapsed"/>
      <WrapPanel Name="More" Margin="0,2,0,0" Visibility="Collapsed"/>
    </StackPanel>
    <Border Name="BadgeBox" Grid.Column="2" CornerRadius="9" Padding="8,2" Background="$($style[2])" VerticalAlignment="Center" Margin="12,0,0,0">
      <TextBlock Name="BadgeText" Text="$($style[3])" FontFamily="Consolas" FontSize="9.5" FontWeight="Bold" Foreground="$($style[1])"/>
    </Border>
    <Button Name="Fix" Grid.Column="3" Style="{DynamicResource XGhost}" Padding="10,5" FontSize="11" Margin="12,0,0,0" VerticalAlignment="Center" Visibility="Collapsed">
      <StackPanel Orientation="Horizontal"><TextBlock Name="FixIcon" Text="&#xE90F;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBlock Name="FixText" VerticalAlignment="Center"/></StackPanel>
    </Button>
  </Grid>
</Border>
"@ }
    # Display : libellé affiché seul (« Thème · point » dans les listes communes) ; Label reste celui du point,
    # repris par les corrections pour retrouver la ligne après la nouvelle analyse.
    $row.FindName('LabelText').Text = if ($Check.PSObject.Properties['Display'] -and $Check.Display) { $Check.Display } else { $Check.Label }
    $row.FindName('DetailText').Text = $Check.Detail
    $row.Tag = @{ Badge = $row.FindName('BadgeBox'); BadgeText = $row.FindName('BadgeText'); Icon = $row.FindName('IconBox'); IconText = $row.FindName('IconText')
                  Base = $style; Past = (Test-PastOnlyRow $Check); Theme = $Theme; Buttons = New-Object System.Collections.ArrayList }
    # Corrigé pendant la séance, encore signalé par d'anciennes erreurs : dit clairement, hors score.
    # L'historique (« déjà essayé », « revenu après… ») et la solution la contrediraient : retirés.
    $fixedNow = [bool]($Theme -and (Test-RowFixedThisSession $Check $Theme))
    if ($fixedNow) {
        $kept = @("$($Check.Detail)" -split ' · ' | Where-Object { $_ -notmatch '^(revenu après|revient|déjà réglé|déjà essayé|déjà réparé|plus de correction|en défaut depuis)' })
        $row.FindName('DetailText').Text = "$($kept -join ' · ') · corrigé pendant la séance : ces erreurs datent d'avant et ne comptent plus dans le score"
    }
    # Mode explique-moi : ce que veut dire le point et ce que ferait la correction proposée.
    if ($script:ExplainMode -and $state -ne 'ok') {
        $why = Get-PointExplanation $Check $Theme
        if ($why) { $row.FindName('DetailText').Text = "$($row.FindName('DetailText').Text)`n→ $why" }
    }
    $more = $row.FindName('More')
    # Point matériel : texte prêt à transmettre au client, avec la pièce à prévoir.
    if ($state -ne 'ok' -and (Get-HardwareAdvice $Check)) {
        $hb = New-IconButton 'E8C8' 'Texte pour le client' 'XGhost' 's'
        $hb.Margin = New-Object Windows.Thickness 0, 6, 8, 0
        $hb.ToolTip = 'Copie un texte simple pour le client : constat, ce que cela veut dire, pièce à prévoir (modèle et n° de série compris)'
        $hb.Tag = $Check
        $hb.Add_Click({ param($s) Copy-HardwareAdvice $s.Tag })
        [void]$more.Children.Add($hb); $more.Visibility = 'Visible'
    }
    if ($NoFix) { return $row }
    if (-not $fixedNow -and $Check.PSObject.Properties['Solution'] -and $Check.Solution) {
        $sol = $row.FindName('SolText')
        $sol.Inlines.Clear()
        $head = New-Object Windows.Documents.Run 'Solution : '; $head.Foreground = Get-Brush $style[1]; $head.FontWeight = 'Bold'
        $sol.Inlines.Add($head); $sol.Inlines.Add((New-Object Windows.Documents.Run $Check.Solution))
        $sol.Visibility = 'Visible'
    }
    $fix = if ($Check.PSObject.Properties['Fix']) { $Check.Fix }
    $arg = if ($Check.PSObject.Properties['FixArg']) { "$($Check.FixArg)" } else { '' }
    if ($fix -and $DiagFixes.Contains($fix) -and $DiagFixes[$fix].NeedsArg -and -not $arg) { $fix = $null }
    # Aucune correction précise : réparation automatique du thème (étapes sûres dans l'ordre), sauf action matérielle.
    $manual = $Check.PSObject.Properties['Manual'] -and $Check.Manual
    if (-not $fix -and $state -ne 'ok' -and -not $manual -and "$($Check.Detail)" -notmatch 'le service tourne de nouveau' -and "$($Check.Id)" -notlike 'cat-*' -and @(Get-AutoRepairSteps $Theme).Count) { $fix = 'AutoRepair' }
    if ($fix -and $DiagFixes.Contains($fix)) {
        $b = $row.FindName('Fix')
        Set-FixButton $b $row.FindName('FixIcon') $row.FindName('FixText') $fix $Theme $arg $Check.Label
        Add-RowButton $row $b
        $b.Visibility = 'Visible'
    }
    if ($state -ne 'ok' -and ($fix -eq 'AutoRepair' -or -not $fix) -and -not ($Check.PSObject.Properties['Solution'] -and $Check.Solution)) {
        # Pas de solution écrite : conseil reconnu, ou étapes de la réparation automatique du thème.
        $sr = Get-RowSolution $Check $Theme
        if ($sr.Text) {
            $sol = $row.FindName('SolText')
            $sol.Inlines.Clear()
            $head = New-Object Windows.Documents.Run $(if ($sr.Kind -eq 'auto') { 'Le bouton fait, dans l''ordre : ' } else { 'Que faire : ' }); $head.Foreground = Get-Brush $style[1]; $head.FontWeight = 'Bold'
            $sol.Inlines.Add($head); $sol.Inlines.Add((New-Object Windows.Documents.Run $sr.Text))
            $sol.Visibility = 'Visible'
        }
    }
    $row
}
#endregion

