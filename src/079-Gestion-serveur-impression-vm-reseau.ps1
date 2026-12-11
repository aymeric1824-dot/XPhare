#region Gestion du serveur : imprimantes partagées, machines virtuelles, DHCP et DNS
# Vues de la section GÉRER (cadre : 439-Interface-gestion-serveur.ps1).
$DnsStaleDays = 30   # enregistrement dynamique d'un poste non renouvelé depuis plus longtemps : ancien

function Test-ServiceExists([string]$Name) { [bool](Get-Service -Name $Name -ErrorAction SilentlyContinue) }

# --- Imprimantes partagées ----------------------------------------------------------------------------------------

function Read-ManagePrinters {
    @(foreach ($p in @(Get-Printer -ErrorAction Stop)) {
        $jobs = @(try { Get-PrintJob -PrinterName $p.Name -ErrorAction Stop } catch { })
        $stuck = @($jobs | Where-Object { "$($_.JobStatus)" -match 'Error|Blocked|Offline|PaperOut|UserIntervention|Deleting' })
        [pscustomobject]@{ Name = "$($p.Name)"; Share = "$($p.ShareName)"; Shared = [bool]$p.Shared; Driver = "$($p.DriverName)"; Port = "$($p.PortName)"
                           Status = "$($p.PrinterStatus)"; Jobs = $jobs.Count; Stuck = $stuck.Count
                           Oldest = @($jobs | Sort-Object SubmittedTime | ForEach-Object SubmittedTime)[0] }
    })
}

function Get-ManagePrintersSections($Info) {
    $row = {
        param($p)
        $old = if ($p.Oldest) { ((Get-Date) - $p.Oldest).TotalMinutes } else { 0 }
        $acts = @()
        if ($p.Jobs) {
            $acts += @{ Label = 'Vider la file'; Name = "Vider la file de $($p.Name)"; Data = @{ Name = $p.Name; Jobs = $p.Jobs }
                        Confirm = { param($d) "Supprimer les $($d.Jobs) document(s) en attente sur « $($d.Name) » ?`n`nLes utilisateurs devront relancer leurs impressions." }
                        Do = { param($d) Invoke-ManageScript "Get-PrintJob -PrinterName $(ConvertTo-PsLiteral $d.Name) -ErrorAction Stop | Remove-PrintJob -ErrorAction Stop" "File de $($d.Name)"; "File de $($d.Name) vidée" } }
        }
        @{ Title = $p.Name; Detail = "$(if ($p.Shared) { "partagée : \\$env:COMPUTERNAME\$($p.Share) · " })pilote $($p.Driver) · port $($p.Port) · $(if ($p.Jobs) { "$($p.Jobs) document(s) en attente$(if ($p.Stuck) { ", dont $($p.Stuck) bloqué(s)" })$(if ($p.Oldest) { ', le plus ancien du {0:dd/MM à HH:mm}' -f $p.Oldest })" } else { 'aucun document en attente' })$(if ($p.Status -and $p.Status -ne 'Normal') { " · état : $($p.Status)" })"
           State = $(if ($p.Stuck) { 'err' } elseif ($old -gt 60 -or ($p.Status -and $p.Status -ne 'Normal')) { 'warn' } else { 'ok' }); Search = "$($p.Share) $($p.Port)"; Actions = $acts }
    }
    $spool = @{ Label = 'Redémarrer le spouleur'; Name = 'Redémarrer le spouleur d''impression'; Data = @{}
                Confirm = "Redémarrer le service d'impression du serveur ?`n`nToutes les impressions en cours sont interrompues quelques secondes ; les documents en attente sont gardés. À faire quand une file reste bloquée après « Vider la file »."
                Do = { param($d) Invoke-ManageScript 'Restart-Service Spooler -Force -ErrorAction Stop' 'Redémarrage du spouleur'; 'Spouleur redémarré' } }
    $virtual = '(?i)^(Microsoft Print to PDF|Microsoft XPS Document Writer|OneNote|Fax|Send To OneNote)'
    @(
        @{ Header = 'IMPRIMANTES PARTAGÉES'; Rows = @($Info | Where-Object { $_.Shared } | Sort-Object Name | ForEach-Object { & $row $_ }); Empty = 'Aucune imprimante partagée par ce serveur.'; Actions = @($spool) }
        @{ Header = 'AUTRES IMPRIMANTES DU SERVEUR'; Rows = @($Info | Where-Object { -not $_.Shared -and $_.Name -notmatch $virtual } | Sort-Object Name | ForEach-Object { & $row $_ }); Empty = 'Aucune.' }
    )
}

$ManageViews['Printers'] = @{ Label = 'Imprimantes partagées'; Title = 'Imprimantes'; Sub = 'files d''attente'; Glyph = 'E749'; Order = 40
    Intro = 'imprimantes du serveur, documents bloqués ; vider une file, redémarrer le spouleur.'
    Available = { Test-ServiceExists 'Spooler' }; Read = 'Read-ManagePrinters'; Functions = @('Read-ManagePrinters'); Build = 'Get-ManagePrintersSections'
    Tools = @('printmanagement.msc') }

# --- DHCP et DNS --------------------------------------------------------------------------------------------------

# Enregistrements dynamiques (horodatés) non renouvelés depuis plus de $Days jours ; les fixes ne sont jamais anciens.
function Get-DnsStaleRecords($Records, [int]$Days, [datetime]$Now = (Get-Date)) {
    @($Records | Where-Object { $_.Stamp -and ($Now - $_.Stamp).TotalDays -gt $Days })
}

function Read-ManageNetwork {
    $r = @{ Dhcp = [bool](Get-Service DHCPServer -ErrorAction SilentlyContinue); Dns = [bool](Get-Service DNS -ErrorAction SilentlyContinue); Scopes = @(); Leases = @(); Zones = @(); Records = @(); Errors = @() }
    if ($r.Dhcp) {
        try {
            $r.Scopes = @(foreach ($s in @(Get-DhcpServerv4Scope -ErrorAction Stop)) {
                $st = Get-DhcpServerv4ScopeStatistics -ScopeId $s.ScopeId -ErrorAction SilentlyContinue
                [pscustomobject]@{ Id = "$($s.ScopeId)"; Name = "$($s.Name)"; Start = "$($s.StartRange)"; End = "$($s.EndRange)"; State = "$($s.State)"
                                   Pct = $(if ($st) { [double]$st.PercentageInUse } else { -1 }); Used = $(if ($st) { [int]$st.InUse } else { 0 }); Free = $(if ($st) { [int]$st.Free } else { 0 }) }
            })
            $r.Leases = @(foreach ($s in $r.Scopes) {
                Get-DhcpServerv4Lease -ScopeId $s.Id -ErrorAction SilentlyContinue | Select-Object -First 1000 | ForEach-Object {
                    [pscustomobject]@{ Scope = $s.Id; Ip = "$($_.IPAddress)"; Mac = "$($_.ClientId)"; Host = "$($_.HostName)"; Kind = "$($_.AddressState)"; Expires = $_.LeaseExpiryTime } }
            })
        }
        catch { $r.Errors += "DHCP : $($_.Exception.Message)" }
    }
    if ($r.Dns) {
        try {
            $zones = @(Get-DnsServerZone -ErrorAction Stop | Where-Object { -not $_.IsAutoCreated -and -not $_.IsReverseLookupZone -and "$($_.ZoneType)" -eq 'Primary' -and $_.ZoneName -ne 'TrustAnchors' -and $_.ZoneName -notlike '_msdcs.*' })
            $r.Zones = @(foreach ($z in $zones) {
                $aging = try { [bool](Get-DnsServerZoneAging -Name $z.ZoneName -ErrorAction Stop).AgingEnabled } catch { $false }
                [pscustomobject]@{ Name = "$($z.ZoneName)"; Aging = $aging; Ad = [bool]$z.IsDsIntegrated }
            })
            $r.Records = @(foreach ($z in $r.Zones) {
                Get-DnsServerResourceRecord -ZoneName $z.Name -RRType A -ErrorAction SilentlyContinue |
                    Where-Object { $_.HostName -notin '@', 'DomainDnsZones', 'ForestDnsZones' } | Select-Object -First 2000 | ForEach-Object {
                        [pscustomobject]@{ Zone = $z.Name; Host = "$($_.HostName)"; Ip = "$($_.RecordData.IPv4Address)"; Stamp = $_.Timestamp } }
            })
        }
        catch { $r.Errors += "DNS : $($_.Exception.Message)" }
    }
    $r
}

function Get-ManageNetworkSections($Info) {
    $out = @()
    $note = if (@($Info.Errors).Count) { "Lecture incomplète : $((@($Info.Errors) | ForEach-Object { "$_".Trim().TrimEnd('.') }) -join ' ; ')" }
    if ($Info.Dhcp) {
        $scopes = foreach ($s in @($Info.Scopes)) {
            @{ Title = "$($s.Id)$(if ($s.Name) { " · $($s.Name)" })"; Detail = "de $($s.Start) à $($s.End) · $(if ($s.Pct -ge 0) { '{0:N0} % occupée ({1} utilisées, {2} libres)' -f $s.Pct, $s.Used, $s.Free } else { 'occupation illisible' }) · $(if ($s.State -eq 'Active') { 'active' } else { 'désactivée' })"
               State = $(if ($s.State -ne 'Active') { 'info' } elseif ($s.Pct -ge 95) { 'err' } elseif ($s.Pct -ge 85) { 'warn' } else { 'ok' }) }
        }
        $leases = foreach ($l in @($Info.Leases | Sort-Object { try { [version]$_.Ip } catch { [version]'0.0' } })) {
            $reserved = $l.Kind -like '*Reservation*'
            $d = @{ Scope = $l.Scope; Ip = $l.Ip; Mac = $l.Mac; Host = $l.Host }
            $acts = @()
            if (-not $reserved) {
                $acts += @{ Label = 'Réserver'; Name = "Réserver $($l.Ip)"; Data = $d
                            Confirm = { param($d) "Réserver l'adresse $($d.Ip) pour $(if ($d.Host) { $d.Host } else { 'cet appareil' }) ($($d.Mac)) ?`n`nL'appareil recevra toujours cette adresse (imprimante, copieur, caméra…)." }
                            Do = { param($d) Invoke-ManageScript "Add-DhcpServerv4Reservation -ScopeId $(ConvertTo-PsLiteral $d.Scope) -IPAddress $(ConvertTo-PsLiteral $d.Ip) -ClientId $(ConvertTo-PsLiteral $d.Mac) -Name $(ConvertTo-PsLiteral $(if ($d.Host) { $d.Host } else { $d.Ip })) -Description 'Réservée avec XPhare' -ErrorAction Stop" "Réservation de $($d.Ip)"; "Adresse $($d.Ip) réservée" } }
            }
            @{ Title = $(if ($l.Host) { $l.Host } else { '(sans nom)' }); Detail = "$($l.Ip) · $($l.Mac) · $(if ($reserved) { 'adresse réservée' } elseif ($l.Expires) { 'bail jusqu''au {0:dd/MM/yyyy à HH:mm}' -f $l.Expires } else { $l.Kind })"
               State = $(if ($reserved) { 'ok' } else { 'info' }); Actions = $acts }
        }
        $out += @{ Header = 'ÉTENDUES DHCP'; Note = $note; Rows = @($scopes); Empty = 'Aucune étendue IPv4.' }
        $out += @{ Header = 'ADRESSES DISTRIBUÉES (BAUX ET RÉSERVATIONS)'; Rows = @($leases); Empty = 'Aucun bail.' }
        $note = $null
    }
    if ($Info.Dns) {
        $zones = foreach ($z in @($Info.Zones)) {
            $recs = @($Info.Records | Where-Object { $_.Zone -eq $z.Name })
            $stale = @(Get-DnsStaleRecords $recs $DnsStaleDays)
            $acts = @()
            if (-not $z.Aging) {
                $acts += @{ Label = 'Nettoyage automatique'; Name = "Nettoyage automatique de la zone $($z.Name)"; Data = @{ Zone = $z.Name }
                            Confirm = { param($d) "Activer le nettoyage automatique de la zone $($d.Zone) ?`n`nLes enregistrements des postes non renouvelés depuis 14 jours (7 + 7) seront supprimés par le serveur DNS. Les enregistrements fixes (serveurs, imprimantes saisies à la main) ne sont jamais touchés." }
                            Do = { param($d) Invoke-ManageScript "Set-DnsServerZoneAging -Name $(ConvertTo-PsLiteral $d.Zone) -Aging `$true -NoRefreshInterval 7.00:00:00 -RefreshInterval 7.00:00:00 -ErrorAction Stop; Set-DnsServerScavenging -ScavengingState `$true -ScavengingInterval 7.00:00:00 -ErrorAction Stop" "Nettoyage de $($d.Zone)"; "Nettoyage automatique activé sur $($d.Zone)" } }
            }
            if ($z.Aging -and $stale.Count) {
                $acts += @{ Label = "Purger les anciens ($($stale.Count))"; Name = "Purger les anciens enregistrements de $($z.Name)"; Data = @{ Zone = $z.Name; Stale = @($stale | ForEach-Object { @{ Host = $_.Host; Ip = $_.Ip } }) }
                            Confirm = { param($d) "Supprimer $(@($d.Stale).Count) enregistrement(s) de postes non renouvelé(s) depuis plus de $DnsStaleDays jours dans $($d.Zone) ?`n`n$((@($d.Stale) | Select-Object -First 15 | ForEach-Object { "•  $($_.Host) → $($_.Ip)" }) -join "`n")$(if (@($d.Stale).Count -gt 15) { "`n…" })`n`nUn poste encore utilisé se réenregistre seul (au redémarrage). Les enregistrements fixes ne sont pas touchés." }
                            Do = { param($d) Invoke-ManageScript (New-DnsPurgeScript $d.Zone $d.Stale) "Purge de $($d.Zone)"; "$(@($d.Stale).Count) enregistrement(s) supprimé(s) dans $($d.Zone)" } }
            }
            @{ Title = $z.Name; Detail = "$($recs.Count) nom(s) de machines · nettoyage automatique $(if ($z.Aging) { 'activé' } else { 'désactivé' }) · $(if ($z.Aging) { "$($stale.Count) ancien(s) (plus de $DnsStaleDays jours)" } else { 'ancienneté inconnue tant que le nettoyage est désactivé (dates non mises à jour)' })$(if ($z.Ad) { ' · intégrée à l''annuaire' })"
               State = $(if (-not $z.Aging) { 'warn' } else { 'ok' }); Actions = $acts }
        }
        $records = foreach ($r in @($Info.Records | Sort-Object Zone, Host)) {
            $d = @{ Zone = $r.Zone; Host = $r.Host; Ip = $r.Ip }
            # Ancienneté fiable seulement si le nettoyage de la zone est activé (sinon les dates ne sont pas mises à jour).
            $aging = [bool](@($Info.Zones | Where-Object { $_.Name -eq $r.Zone })[0]).Aging
            $old = $aging -and $r.Stamp -and ((Get-Date) - $r.Stamp).TotalDays -gt $DnsStaleDays
            @{ Title = "$($r.Host).$($r.Zone)"; Detail = "$($r.Ip) · $(if ($r.Stamp) { 'mis à jour le {0:dd/MM/yyyy}' -f $r.Stamp } else { 'fixe (saisi à la main)' })"; State = $(if ($old) { 'warn' } else { 'ok' })
               Actions = @(@{ Label = 'Supprimer'; Name = "Supprimer $($r.Host).$($r.Zone) ($($r.Ip))"; Data = $d
                              Confirm = { param($d) "Supprimer l'enregistrement $($d.Host).$($d.Zone) → $($d.Ip) ?`n`nLe nom ne répond plus jusqu'au prochain enregistrement du poste (redémarrage, ou ipconfig /registerdns sur le poste). À faire quand un nom pointe vers une mauvaise adresse." }
                              Do = { param($d) Invoke-ManageScript (New-DnsPurgeScript $d.Zone @(@{ Host = $d.Host; Ip = $d.Ip })) "Suppression de $($d.Host)"; "$($d.Host).$($d.Zone) supprimé" } }) }
        }
        $out += @{ Header = 'ZONES DNS'; Note = $note; Rows = @($zones); Empty = 'Aucune zone principale.' }
        $out += @{ Header = 'NOMS DES MACHINES (ENREGISTREMENTS A)'; Rows = @($records); Empty = 'Aucun enregistrement.' }
    }
    $out
}

function New-DnsPurgeScript([string]$Zone, $Records) {
    $lines = @("`$z = $(ConvertTo-PsLiteral $Zone)", '$fail = @()')
    foreach ($r in @($Records)) {
        $lines += "try { Remove-DnsServerResourceRecord -ZoneName `$z -RRType A -Name $(ConvertTo-PsLiteral $r.Host) -RecordData $(ConvertTo-PsLiteral $r.Ip) -Force -ErrorAction Stop } catch { `$fail += $(ConvertTo-PsLiteral $r.Host) }"
    }
    $lines += 'if ($fail.Count) { throw "non supprimé(s) : $($fail -join '', '')" }'
    $lines -join "`r`n"
}

$ManageViews['Network'] = @{ Label = 'DHCP et DNS'; Title = 'DHCP'; Sub = 'DNS'; Glyph = 'E968'; Order = 60
    Intro = 'étendues et baux DHCP, zones et noms DNS ; réserver une adresse, purger les anciens noms.'
    Available = { (Test-ServiceExists 'DHCPServer') -or (Test-ServiceExists 'DNS') }; Read = 'Read-ManageNetwork'; Functions = @('Read-ManageNetwork'); Build = 'Get-ManageNetworkSections'
    Tools = @('dhcpmgmt.msc', 'dnsmgmt.msc') }

# --- Machines virtuelles (Hyper-V) --------------------------------------------------------------------------------

function Read-ManageVms {
    @(foreach ($vm in @(Get-VM -ErrorAction Stop)) {
        $snaps = @(Get-VMSnapshot -VM $vm -ErrorAction SilentlyContinue)
        $disk = (@(Get-VMHardDiskDrive -VM $vm -ErrorAction SilentlyContinue | ForEach-Object { try { (Get-VHD -Path $_.Path -ErrorAction Stop).FileSize } catch { 0 } }) | Measure-Object -Sum).Sum
        [pscustomobject]@{ Name = "$($vm.Name)"; Id = "$($vm.Id)"; State = "$($vm.State)"; Uptime = $vm.Uptime; Memory = [int64]$vm.MemoryAssigned; Cpu = [int]$vm.ProcessorCount
                           Repl = "$($vm.ReplicationHealth)"; Snaps = $snaps.Count; OldestSnap = @($snaps | Sort-Object CreationTime | ForEach-Object CreationTime)[0]; Disk = [int64]$disk }
    })
}

# Actions selon l'état : démarrer (arrêtée, enregistrée), reprendre (en pause), arrêter proprement ou enregistrer (en marche).
function Get-VmActions($V) {
    $d = @{ Id = $V.Id; Name = $V.Name }
    $id = "Get-VM -Id $(ConvertTo-PsLiteral $V.Id) -ErrorAction Stop"
    $run = { param($d) Invoke-ManageScript $d.Cmd "$($d.Verb) de $($d.Name)"; "$($d.Name) : $($d.Done)" }
    switch ($V.State) {
        { $_ -in 'Off', 'Saved' } { @{ Label = 'Démarrer'; Name = "Démarrer $($V.Name)"; Data = $d + @{ Cmd = "$id | Start-VM -ErrorAction Stop"; Verb = 'Démarrage'; Done = 'démarrée' }; Do = $run } }
        'Paused' { @{ Label = 'Reprendre'; Name = "Reprendre $($V.Name)"; Data = $d + @{ Cmd = "$id | Resume-VM -ErrorAction Stop"; Verb = 'Reprise'; Done = 'reprise' }; Do = $run } }
        'Running' {
            @{ Label = 'Arrêter proprement'; Name = "Arrêter $($V.Name)"; Data = $d + @{ Cmd = "$id | Stop-VM -Force -ErrorAction Stop"; Verb = 'Arrêt'; Done = 'arrêtée' }; Do = $run
               Confirm = { param($d) "Arrêter proprement la machine $($d.Name) ?`n`nWindows est arrêté dans la machine (comme Démarrer › Arrêter) : ses utilisateurs sont déconnectés, ses services et partages interrompus jusqu'au redémarrage." } }
            @{ Label = 'Enregistrer'; Name = "Enregistrer $($V.Name)"; Data = $d + @{ Cmd = "$id | Save-VM -ErrorAction Stop"; Verb = 'Enregistrement'; Done = 'enregistrée' }; Do = $run
               Confirm = { param($d) "Enregistrer la machine $($d.Name) ?`n`nSon état (mémoire comprise) est écrit sur le disque et elle s'arrête : elle ne répond plus jusqu'à « Démarrer », où elle reprend exactement là où elle en était." } }
        }
    }
}

function Get-ManageVmsSections($Info) {
    $fr = @{ Running = 'en marche'; Off = 'arrêtée'; Saved = 'enregistrée'; Paused = 'en pause'; Starting = 'démarrage'; Stopping = 'arrêt en cours' }
    $rows = foreach ($v in @($Info | Sort-Object Name)) {
        $snapOld = $v.OldestSnap -and ((Get-Date) - $v.OldestSnap).TotalDays -gt 7
        $state = switch ($v.State) { 'Running' { 'ok' } 'Off' { 'info' } default { 'warn' } }
        if ($snapOld -and $state -eq 'ok') { $state = 'warn' }
        if ($v.Repl -eq 'Critical') { $state = 'err' }
        $snapText = if ($v.Snaps) { " · $($v.Snaps) point(s) de contrôle, le plus ancien du {0:dd/MM/yyyy}" -f $v.OldestSnap }
        @{ Title = $v.Name
           Detail = "$(if ($fr[$v.State]) { $fr[$v.State] } else { $v.State })$(if ($v.State -eq 'Running' -and $v.Uptime) { " depuis $([int][math]::Floor($v.Uptime.TotalDays)) j" }) · $('{0:N0}' -f ($v.Memory / 1GB)) Go · $($v.Cpu) processeur(s) · disques $('{0:N0}' -f ($v.Disk / 1GB)) Go$snapText$(if ($v.Repl -and $v.Repl -ne 'NotApplicable') { " · réplication : $($v.Repl)" })"
           State = $state; Actions = @(Get-VmActions $v) }
    }
    @(@{ Header = 'MACHINES VIRTUELLES'; Rows = @($rows); Empty = 'Aucune machine virtuelle.'
         Note = 'Point orange : machine ni en marche ni arrêtée, ou point de contrôle de plus de 7 jours (il grossit et ralentit la machine : à supprimer dans le Gestionnaire Hyper-V).' })
}

$ManageViews['Vms'] = @{ Label = 'Machines virtuelles'; Title = 'Machines'; Sub = 'virtuelles'; Glyph = 'E7F8'; Order = 70
    Intro = 'machines Hyper-V, état, points de contrôle ; démarrer, arrêter proprement, enregistrer.'
    Available = { Test-ServiceExists 'vmms' }; Read = 'Read-ManageVms'; Functions = @('Read-ManageVms'); Build = 'Get-ManageVmsSections'
    Tools = @('virtmgmt.msc') }
#endregion
