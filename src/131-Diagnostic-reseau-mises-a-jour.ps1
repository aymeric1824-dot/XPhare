function Get-DiagNetwork {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }

    # Npcap (Wireshark) se déclare carte physique toujours branchée : écartée, elle cachait une vraie absence de réseau.
    $up = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'loopback|npcap' })
    if (-not $up.Count) { & $add 'Carte réseau' 'err' 'Aucune carte connectée : câble débranché, Wi-Fi coupé ou mode avion' 'NetStack'; return , $rows }
    foreach ($a in $up) {
        $wifi = "$($a.PhysicalMediaType)" -match '802\.11|Wireless' -or $a.NdisPhysicalMedium -eq 9
        if ($wifi) {
            $w = (Get-NetshLines 'wlan show interfaces') -join "`n"
            $sig = if ($w -match 'Signal\s*:\s*(\d+)\s*%') { [int]$Matches[1] }
            $ssid = if ($w -match '(?m)^\s*SSID\s*:\s*(.+)$') { $Matches[1].Trim() }
            $ch = if ($w -match '(?m)^\s*(Canal|Channel)\s*:\s*(\d+)') { [int]$Matches[2] }
            $band = if ($w -match '(?m)^\s*(Bande|Band)\s*:\s*(.+)$') { $Matches[2].Trim() } elseif ($ch) { if ($ch -gt 14) { '5 GHz' } else { '2,4 GHz' } }
            $state = if ($sig -and $sig -lt 40) { 'err' } elseif (($sig -and $sig -lt 60) -or $band -match '^2') { 'warn' } else { 'ok' }
            $tip = if ($sig -and $sig -lt 60) { ' · signal faible : rapprocher le PC de la borne' } elseif ($band -match '^2') { ' · 2,4 GHz : plus lent et plus encombré que le 5 GHz' }
            & $add 'Connexion Wi-Fi' $state ("« $ssid » · $(if ($sig) { "signal $sig %" } else { 'signal non lu' })$(if ($band) { " · $band" }) · $($a.LinkSpeed)$tip")
        }
        else {
            $slow = $a.ReceiveLinkSpeed -and $a.ReceiveLinkSpeed -lt 1e9
            & $add 'Connexion filaire' $(if ($slow) { 'warn' } else { 'ok' }) ("$($a.InterfaceDescription) · $($a.LinkSpeed)$(if ($slow) { ' · moins de 1 Gb/s : câble, prise murale ou port du switch à vérifier' })")
        }
    }

    # Carte active : erreurs de transmission (câble, prise), économie d'énergie (micro-coupures), âge du pilote.
    $classKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
    foreach ($a in $up) {
        $parts = @(); $state = 'ok'; $fix = $null
        # Clé de la carte : pilote (version, date, éditeur) et économie d'énergie. Plus rapide que Win32_PnPSignedDriver (≈ 5 s).
        $sub = Get-ChildItem $classKey -ErrorAction SilentlyContinue | Where-Object { (Get-ItemProperty $_.PSPath -Name NetCfgInstanceId -ErrorAction SilentlyContinue).NetCfgInstanceId -eq $a.InterfaceGuid } | Select-Object -First 1
        $drv = if ($sub) { Get-ItemProperty $sub.PSPath -ErrorAction SilentlyContinue }
        if ($drv.DriverVersion) {
            $date = try { [datetime]::ParseExact("$($drv.DriverDate)", 'M-d-yyyy', [Globalization.CultureInfo]::InvariantCulture) } catch { $null }
            $age = if ($date) { ((Get-Date) - $date).TotalDays / 365.25 } else { 0 }
            $parts += 'pilote {0} {1}{2}' -f $drv.ProviderName, $drv.DriverVersion, $(if ($date) { ' du {0:dd/MM/yyyy}' -f $date })
            # Carte virtuelle (Npcap, Hyper-V, VPN…) ou pilote fourni avec Windows (date standard 21/06/2006) : l'âge ne veut rien dire.
            $virtual = $a.Virtual -or "$($a.InterfaceDescription)" -match '(?i)loopback|npcap|hyper-v|virtualbox|vmware|\btap\b|wireguard|vpn'
            $inbox = "$($drv.ProviderName)" -eq 'Microsoft' -and $date -and $date.ToString('yyyy-MM-dd') -eq '2006-06-21'
            if ($age -gt 3 -and -not $virtual -and -not $inbox) { $state = 'warn'; $fix = 'DriverUpdate'; $parts += 'pilote de plus de 3 ans : mettre à jour (Windows Update, sinon outil du constructeur)' }
        }
        $st = Get-NetAdapterStatistics -Name $a.Name -ErrorAction SilentlyContinue
        if ($st) {
            $total = [double]$st.ReceivedUnicastPackets + $st.ReceivedMulticastPackets + $st.ReceivedBroadcastPackets + $st.SentUnicastPackets + $st.SentMulticastPackets + $st.SentBroadcastPackets
            $errs = [double]$st.ReceivedPacketErrors + $st.OutboundPacketErrors
            $parts += '{0:N0} erreur(s) sur {1:N0} paquets' -f $errs, $total
            if ($errs -gt 100 -and $total -and $errs / $total -gt 0.001) { $state = 'warn'; $parts += 'taux d''erreurs élevé : câble, prise murale ou port du switch' }
        }
        if ($sub) {
            $pnp = [int]$drv.PnPCapabilities
            if (($pnp -band 0x18) -ne 0x18) { if ($state -eq 'ok') { $state = 'warn' }; $fix = 'NetPower'; $parts += 'Windows peut éteindre la carte pour économiser l''énergie : cause fréquente de micro-coupures' }
            else { $parts += 'économie d''énergie désactivée' }
        }
        & $add "Carte $($a.Name)" $state ($parts -join ' · ') $fix ('carte-' + (ConvertTo-DiagSlug "$($a.InterfaceDescription)"))
    }

    $profiles = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)
    $cat = @{ Public = 'Public'; Private = 'Privé'; DomainAuthenticated = 'Domaine' }
    $public = @($profiles | Where-Object { "$($_.NetworkCategory)" -eq 'Public' })
    if ($public.Count) { & $add 'Type de réseau' 'warn' ("« $(($public | ForEach-Object Name) -join ' », « ') » en Public : partages, imprimantes et NAS du réseau invisibles. Passer en Privé sur un réseau de confiance") 'NetPrivate' }
    elseif ($profiles.Count) { & $add 'Type de réseau' 'ok' (($profiles | ForEach-Object { "« $($_.Name) » : $($cat["$($_.NetworkCategory)"])" }) -join ' · ') }

    $hostsFile = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    $entries = @(Get-Content -LiteralPath $hostsFile -ErrorAction SilentlyContinue | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ -and $_ -notmatch '^(127\.0\.0\.1|::1)\s+localhost$' })
    if (-not (Test-Path -LiteralPath $hostsFile)) { & $add 'Fichier hosts' 'warn' 'Absent : le client DNS de Windows signale une erreur à chaque démarrage (n° 1012) ; le recréer par défaut' 'HostsReset' }
    elseif ($entries.Count) { & $add 'Fichier hosts' 'warn' ("$($entries.Count) redirection(s) : $(($entries | Select-Object -First 4) -join ' · ')$(if ($entries.Count -gt 4) { ' …' }) · ajoutées par un logiciel, un ancien réglage ou un logiciel malveillant") 'HostsReset' }
    else { & $add 'Fichier hosts' 'ok' 'Aucune redirection' }

    $conflicts = @(Get-DiagEvents 'System' 'Tcpip' 4199)
    if ($conflicts.Count) {
        $mac = if ($conflicts[0].Message -match '([0-9A-Fa-f]{2}[-:]){5}[0-9A-Fa-f]{2}') { $Matches[0] }
        & $add "Conflit d'adresse IP · 30 jours" 'err' ("{0} · dernier le {1:dd/MM à HH:mm}{2} · deux appareils ont la même adresse : adresse fixe en double ou deux serveurs DHCP" -f $conflicts.Count, $conflicts[0].TimeCreated, $(if ($mac) { " avec l'appareil $mac" })) 'DnsRenew'
    }
    else { & $add "Conflit d'adresse IP · 30 jours" 'ok' 'Aucun' }

    # Lecteurs réseau : serveur testé sur le port des partages (445), sans attendre le long délai de l'Explorateur.
    $drives = @{}
    foreach ($k in Get-ChildItem 'HKCU:\Network' -ErrorAction SilentlyContinue) { $drives["$($k.PSChildName.ToUpper()):"] = (Get-ItemProperty $k.PSPath).RemotePath }
    foreach ($d in Get-CimInstance Win32_MappedLogicalDisk -ErrorAction SilentlyContinue) { $drives[$d.Name] = $d.ProviderName }
    if ($drives.Count) {
        $bad = @(); $okList = @(); $seen = @{}
        foreach ($l in $drives.Keys | Sort-Object) {
            $path = $drives[$l]
            $srv = ($path -split '\\' | Where-Object { $_ })[0]
            if ($srv -and -not $seen.ContainsKey("$srv")) { $seen["$srv"] = Test-TcpPort $srv 445 3000 }
            if ($srv -and $seen["$srv"]) { $okList += "$l $path" } else { $bad += "$l $path" }
        }
        & $add 'Lecteurs réseau' $(if ($bad.Count) { 'err' } else { 'ok' }) $(
            if ($bad.Count) { "Injoignable(s) : $($bad -join ', ') · serveur éteint, hors du réseau du client ou VPN coupé$(if ($okList.Count) { " · accessibles : $($okList -join ', ')" })" } else { $okList -join ' · ' })
    }

    $cfg = @(Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.NetAdapter.Status -eq 'Up' -and $_.IPv4Address })
    $main = $cfg | Where-Object IPv4DefaultGateway | Select-Object -First 1
    if (-not $main) {
        if (@($cfg | ForEach-Object { $_.IPv4Address.IPAddress }) -match '^169\.254\.') { & $add 'Adresse IP' 'err' "Adresse 169.254.x.x : aucun serveur DHCP n'a répondu (box, câble, VLAN ou borne Wi-Fi)" 'DnsRenew' }
        else { & $add 'Adresse IP' 'err' "Aucune passerelle : pas d'accès en dehors du réseau local" 'DnsRenew' }
        return , $rows
    }
    $ip = @($main.IPv4Address)[0].IPAddress
    $gw = @($main.IPv4DefaultGateway)[0].NextHop
    $dns = @($main.DNSServer | Where-Object AddressFamily -eq 2 | ForEach-Object ServerAddresses)
    $dhcp = "$((Get-NetIPInterface -InterfaceIndex $main.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).Dhcp)" -eq 'Enabled'
    & $add 'Adresse IP' 'ok' "$ip $(if ($dhcp) { '(DHCP)' } else { '(fixe)' }) · passerelle $gw · DNS $($dns -join ', ')"

    $ping = New-Object Net.NetworkInformation.Ping
    $replies = @(foreach ($i in 1..4) { try { $ping.Send($gw, 1000) } catch { } }) | Where-Object { "$($_.Status)" -eq 'Success' }
    if (-not @($replies).Count) { & $add 'Passerelle (box ou routeur)' 'warn' "$gw ne répond pas au ping : normal si la box le bloque, sinon câble, borne ou box en cause" }
    else {
        $ms = (@($replies) | Measure-Object RoundtripTime -Average).Average
        $loss = 4 - @($replies).Count
        & $add 'Passerelle (box ou routeur)' $(if ($loss -or $ms -gt 30) { 'warn' } else { 'ok' }) ('{0} · {1:N0} ms · {2} perte(s) sur 4{3}' -f $gw, $ms, $loss, $(if ($loss -or $ms -gt 30) { ' · liaison instable' }))
    }

    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { Resolve-DnsName 'www.microsoft.com' -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | Out-Null; & $add 'DNS' 'ok' ('Noms résolus en {0:N0} ms' -f $sw.Elapsed.TotalMilliseconds) }
    catch { & $add 'DNS' 'err' "Les serveurs DNS ($($dns -join ', ')) ne répondent pas : sites inaccessibles par leur nom" 'DnsRenew' }

    $internet = $false
    try {
        $r = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
        $internet = $r.Content -eq 'Microsoft Connect Test'
        & $add 'Accès à Internet' $(if ($internet) { 'ok' } else { 'warn' }) $(if ($internet) { 'Internet répond' } else { 'Réponse inattendue : portail de connexion (hôtel, réseau invité) ou filtrage' })
    }
    catch { & $add 'Accès à Internet' 'err' "Internet ne répond pas : $($_.Exception.Message)" }

    $is = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    $via = @()
    if ($is.ProxyEnable -eq 1 -and $is.ProxyServer) { $via += "proxy $($is.ProxyServer)" }
    if ($is.AutoConfigURL) { $via += "script de proxy $($is.AutoConfigURL)" }
    $via += @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'VPN|TAP-|WireGuard|Fortinet|AnyConnect|PANGP|GlobalProtect|SonicWall|Wintun|TUN' } | ForEach-Object { "VPN $($_.InterfaceDescription)" })
    & $add 'Proxy et VPN' $(if ($via.Count) { 'warn' } else { 'ok' }) $(if ($via.Count) { ($via -join ' · ') + ' · à couper pour tester si le problème vient de là' } else { 'Aucun : connexion directe' })

    # Proxy de Windows (WinHTTP : Windows Update, winget, services, Office en partie) comparé à celui des navigateurs
    # (WinINET) : différents, certains logiciels passent et d'autres non.
    $wh = "$((Get-NetshLines 'winhttp show proxy') -join ' ')"
    $whProxy = if ($wh -match '(?:Proxy Server\(s\)|Serveur\(s\) proxy)\s*:\s*(\S+)') { $Matches[1] } else { '' }
    $ieProxy = if ($is.ProxyEnable -eq 1 -and $is.ProxyServer) { "$($is.ProxyServer)" } else { '' }
    if ($wh) {
        if ($ieProxy -and -not $whProxy) { & $add 'Proxy de Windows (WinHTTP)' 'warn' "Navigateurs via le proxy $ieProxy, mais Windows en accès direct : Windows Update, winget ou Office peuvent échouer alors que les sites s'ouvrent · aligner sur le proxy des navigateurs" 'ProxySync' }
        elseif ($whProxy -and -not $ieProxy -and -not $is.AutoConfigURL) { & $add 'Proxy de Windows (WinHTTP)' 'warn' "Windows passe par le proxy $whProxy alors que les navigateurs vont en direct : reste d'un ancien réseau ou d'un logiciel ? Mises à jour et activation peuvent échouer hors de ce réseau" 'ProxyReset' }
        elseif ($whProxy -and $ieProxy -and $whProxy -ne $ieProxy) { & $add 'Proxy de Windows (WinHTTP)' 'warn' "Windows passe par $whProxy et les navigateurs par $ieProxy : certains logiciels peuvent échouer · aligner sur le proxy des navigateurs" 'ProxySync' }
        else { & $add 'Proxy de Windows (WinHTTP)' 'ok' $(if ($whProxy) { "$whProxy (comme les navigateurs)" } else { 'Accès direct, comme les navigateurs' }) }
    }

    # Connexion HTTPS interceptée (pare-feu, antivirus, proxy filtrant) : le certificat présenté n'est pas celui de l'éditeur
    # mais celui de l'équipement. Cause fréquente de « certificat refusé » (winget, Office, Teams, logiciels métier).
    if ($internet) {
        $known = 'DigiCert|Microsoft|GlobalSign|Google Trust|GTS |Sectigo|Let''s Encrypt|ISRG|Entrust|Baltimore|Amazon|Starfield|Go Daddy|GeoTrust|Thawte|Comodo|USERTrust|IdenTrust|Certum|Buypass|Actalis|SSL\.com|Cloudflare'
        $seen = foreach ($h in 'login.microsoftonline.com', 'www.google.com') {
            $tcp = New-Object Net.Sockets.TcpClient
            try {
                $ar = $tcp.BeginConnect($h, 443, $null, $null)
                if (-not $ar.AsyncWaitHandle.WaitOne(4000)) { continue }
                $tcp.EndConnect($ar)
                $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, ({ $true } -as [Net.Security.RemoteCertificateValidationCallback]))
                $ssl.ReadTimeout = 4000; $ssl.WriteTimeout = 4000
                $ssl.AuthenticateAsClient($h)
                $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $ssl.RemoteCertificate
                $issuer = if ($cert.Issuer -match 'O=("[^"]+"|[^,]+)') { $Matches[1].Trim('"') } elseif ($cert.Issuer -match 'CN=([^,]+)') { $Matches[1] } else { $cert.Issuer }
                $ssl.Dispose()
                [pscustomobject]@{ Host = $h; Issuer = $issuer; Known = $cert.Issuer -match $known }
            }
            catch { }
            finally { $tcp.Close() }
        }
        $odd = @($seen | Where-Object { -not $_.Known })
        if ($odd.Count) { & $add 'Connexions sécurisées (HTTPS)' 'warn' "Interceptées par « $(($odd | ForEach-Object Issuer | Sort-Object -Unique) -join ', ') » ($(($odd | ForEach-Object Host) -join ', ')) : pare-feu, antivirus ou proxy qui inspecte le HTTPS · si winget, Office ou un logiciel refuse le certificat : exclure ces sites de l'inspection, ou installer le certificat de l'équipement sur le poste" }
        elseif (@($seen).Count) { & $add 'Connexions sécurisées (HTTPS)' 'ok' "Certificats des éditeurs reçus tels quels ($(($seen | ForEach-Object Issuer | Sort-Object -Unique) -join ', ')) : pas d'inspection" }
    }

    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs.PartOfDomain) {
        $dom = $cs.Domain
        $dc = try { [DirectoryServices.ActiveDirectory.Domain]::GetComputerDomain().FindDomainController().Name } catch { $null }
        if (-not $dc) { & $add 'Domaine' 'err' "Aucun contrôleur du domaine $dom joignable : PC hors du réseau du client, DNS du client absent ou VPN coupé" }
        else {
            $parts = @("$dom · contrôleur $dc"); $state = 'ok'; $fix = $null
            $skew = (& w32tm.exe /stripchart /computer:$dc /samples:1 /dataonly 2>$null) -join ' '
            if ($skew -match '([+-]\d+[\.,]\d+)s') {
                $s = [math]::Abs([double]($Matches[1] -replace ',', '.'))
                $parts += 'décalage horaire {0:N1} s' -f $s
                if ($s -gt 120) { $state = 'err'; $fix = 'TimeSync'; $parts += 'trop grand : connexions au domaine refusées au-delà de 5 min' } elseif ($s -gt 30) { $state = 'warn'; $fix = 'TimeSync' }
            }
            if ($IsAdmin) {
                if (Test-ComputerSecureChannel -ErrorAction SilentlyContinue) { $parts += "relation d'approbation OK" }
                else { $state = 'err'; $fix = 'SecureChannel'; $parts += "relation d'approbation cassée : « la relation entre cette station de travail et le domaine principal a échoué »" }
            }
            else { $parts += "relation d'approbation vérifiable en administrateur" }
            & $add 'Domaine' $state ($parts -join ' · ') $fix
        }
    }
    , $rows
}

# Connexion principale : carte, adresse, préfixe, passerelle, DNS (utilisée par les analyses réseau approfondies).
function Get-MainIPv4 {
    $c = Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.NetAdapter.Status -eq 'Up' -and $_.IPv4DefaultGateway } | Select-Object -First 1
    if (-not $c) { return }
    $a = @($c.IPv4Address)[0]
    [pscustomobject]@{ Index = $c.InterfaceIndex; Ip = $a.IPAddress; Prefix = [int]$a.PrefixLength; Gateway = @($c.IPv4DefaultGateway)[0].NextHop
                       Dns = @($c.DNSServer | Where-Object AddressFamily -eq 2 | ForEach-Object ServerAddresses); Alias = $c.InterfaceAlias }
}

function Get-DiagNetDeep {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $main = Get-MainIPv4
    $ping = New-Object Net.NetworkInformation.Ping
    $vpnPattern = 'VPN|TAP-|WireGuard|Fortinet|AnyConnect|PANGP|GlobalProtect|SonicWall|Wintun|TUN'

    # Wi-Fi : décrochages des 7 derniers jours (journal WLAN-AutoConfig) et réseaux voisins.
    $wifi = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { "$($_.PhysicalMediaType)" -match '802\.11|Wireless' -or $_.NdisPhysicalMedium -eq 9 } | Select-Object -First 1
    if ($wifi) {
        $wlog = 'Microsoft-Windows-WLAN-AutoConfig/Operational'
        $disc = @(Get-DiagEvents $wlog -Id 8003 -Days 7)
        $fail = @(Get-DiagEvents $wlog -Id 8002 -Days 7)
        $conn = @(Get-DiagEvents $wlog -Id 8001 -Days 7)
        $reason = { param($e) if ($e.Message -match '(?m)^\s*(Raison|Reason)\s*:\s*(.+?)\s*$') { $Matches[2] } }
        $top = (@($disc) + @($fail) | ForEach-Object { & $reason $_ } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) × $($_.Count)" }) -join ' · '
        $bssids = @($conn | ForEach-Object { if ($_.Message -match '(?m)BSSID\s*:\s*([0-9a-fA-F:-]{17})') { $Matches[1].ToLower() } } | Sort-Object -Unique)
        if ($disc.Count + $fail.Count + $conn.Count) {
            & $add 'Décrochages Wi-Fi · 7 jours' $(if ($disc.Count + $fail.Count -gt 25) { 'err' } elseif ($disc.Count + $fail.Count -gt 10) { 'warn' } else { 'ok' }) (
                '{0} connexion(s), {1} déconnexion(s), {2} échec(s){3}{4}' -f $conn.Count, $disc.Count, $fail.Count, $(if ($bssids.Count) { " · $($bssids.Count) borne(s) différente(s)" }), $(if ($top) { " · raisons : $top" }))
        }
        elseif (-not $IsAdmin) { & $add 'Décrochages Wi-Fi · 7 jours' 'warn' 'Journal Wi-Fi lisible en administrateur seulement' }

        $cur = (Get-NetshLines 'wlan show interfaces') -join "`n"
        $myCh = if ($cur -match '(?m)^\s*(Canal|Channel)\s*:\s*(\d+)') { [int]$Matches[2] }
        $mySsid = if ($cur -match '(?m)^\s*SSID\s*:\s*(.+)$') { $Matches[1].Trim() }
        $nets = @(); $ssid = $null; $n = $null
        foreach ($l in @(Get-NetshLines 'wlan show networks mode=bssid')) {
            if ($l -match '^SSID \d+\s*:\s*(.*)$') { $ssid = $Matches[1].Trim() }
            elseif ($l -match '^\s*BSSID \d+\s*:\s*(\S+)') { $n = [pscustomobject]@{ Ssid = $ssid; Bssid = $Matches[1]; Signal = 0; Ch = 0 }; $nets += $n }
            elseif ($n -and $l -match '^\s*Signal\s*:\s*(\d+)\s*%') { $n.Signal = [int]$Matches[1] }
            elseif ($n -and $l -match '^\s*(Canal|Channel)\s*:\s*(\d+)') { $n.Ch = [int]$Matches[2] }
        }
        if (-not $nets.Count) { & $add 'Réseaux Wi-Fi voisins' 'warn' 'Liste indisponible : la localisation de Windows doit être activée pour lister les réseaux (Windows 11 24H2 et plus)' }
        else {
            $others = @($nets | Where-Object { $_.Ssid -ne $mySsid -and $_.Signal -ge 25 })
            $detail = "$(@($nets.Ssid | Sort-Object -Unique).Count) réseau(x), $($nets.Count) borne(s) visible(s)"
            $state = 'ok'
            if ($myCh) {
                # 2,4 GHz : un canal déborde sur ses voisins (±4) ; 5 GHz : même canal seulement.
                $near = @($others | Where-Object { if ($myCh -le 14) { $_.Ch -le 14 -and [math]::Abs($_.Ch - $myCh) -le 4 } else { $_.Ch -eq $myCh } })
                $detail += " · $($near.Count) autre(s) réseau(x) sur le canal $myCh ou à côté"
                if ($myCh -le 14) {
                    $load = foreach ($c in 1, 6, 11) { [pscustomobject]@{ C = $c; N = @($others | Where-Object { $_.Ch -le 14 -and [math]::Abs($_.Ch - $c) -le 4 }).Count } }
                    $best = $load | Sort-Object N | Select-Object -First 1
                    if ($near.Count -ge 3) { $state = 'warn'; $detail += " · canal encombré : régler la borne sur le canal $($best.C) ($($best.N) voisin(s)) ou passer en 5 GHz" }
                }
                elseif ($near.Count -ge 3) { $state = 'warn'; $detail += ' · canal encombré : choisir un autre canal 5 GHz sur la borne' }
            }
            & $add 'Réseaux Wi-Fi voisins' $state $detail
        }
    }
    else { & $add 'Wi-Fi' 'ok' 'Pas de carte Wi-Fi active : connexion filaire' }

    if (-not $main) { & $add 'Analyse approfondie' 'err' 'Aucune passerelle : rien à analyser au-delà du réseau local' 'DnsRenew'; return , $rows }

    # Chemin vers Internet : réponse de chaque étape (durée d'aller-retour mesurée ici, la valeur Windows étant nulle hors arrivée).
    $hops = @(); $reached = $false
    $data = New-Object byte[] 32
    for ($ttl = 1; $ttl -le 15; $ttl++) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $r = try { $ping.Send('1.1.1.1', 1000, $data, (New-Object Net.NetworkInformation.PingOptions $ttl, $true)) } catch { $null }
        $ok = $r -and "$($r.Status)" -in 'Success', 'TtlExpired'
        $hops += [pscustomobject]@{ T = $ttl; A = $(if ($ok) { "$($r.Address)" } else { '*' }); Ms = $(if ($ok) { [int]$sw.ElapsedMilliseconds } else { $null }) }
        if ($r -and "$($r.Status)" -eq 'Success') { $reached = $true; break }
    }
    $answered = @($hops | Where-Object { $null -ne $_.Ms })
    $jump = $null
    for ($i = 1; $i -lt $answered.Count; $i++) { if ($answered[$i].Ms - $answered[$i - 1].Ms -gt 80) { $jump = $answered[$i]; break } }
    $path = ($hops | ForEach-Object { if ($null -ne $_.Ms) { "$($_.T)·$($_.A) $($_.Ms) ms" } else { "$($_.T)·*" } }) -join '  ›  '
    # Ping bloqué par un pare-feu alors qu'Internet répond en HTTPS : avertissement seulement.
    $web = if (-not $reached) { Test-TcpPort '1.1.1.1' 443 }
    & $add 'Chemin vers Internet' $(if (-not $reached -and -not $web) { 'err' } elseif (-not $reached) { 'warn' } elseif ($jump) { 'warn' } else { 'ok' }) $(
        if (-not $reached -and $web) { "Ping bloqué vers Internet (pare-feu), mais le web répond · $path" }
        elseif (-not $reached) { "Internet non atteint (dernière étape qui répond : $(@($answered)[-1].A)) · $path" }
        elseif ($jump) { "Ralentissement à l'étape $($jump.T) ($($jump.A)) · $path" }
        else { "$($hops.Count) étape(s) jusqu'à Internet · $path" })

    # Taille maximale des paquets (MTU) : plus grand ping « ne pas fragmenter » qui passe. 1500 = normal, 1492 = fibre ou ADSL (PPPoE).
    $df = New-Object Net.NetworkInformation.PingOptions 64, $true
    $fits = { param($size) try { "$($ping.Send('1.1.1.1', 1000, (New-Object byte[] $size), $df).Status)" -eq 'Success' } catch { $false } }
    if (& $fits 1472) { & $add 'Taille des paquets (MTU)' 'ok' '1500 octets : normal' }
    elseif (-not (& $fits 1200)) { & $add 'Taille des paquets (MTU)' 'warn' 'Non mesurée : les pings vers Internet sont bloqués' }
    else {
        $lo = 1200; $hi = 1472
        while ($hi - $lo -gt 1) { $mid = [int](($lo + $hi) / 2); if (& $fits $mid) { $lo = $mid } else { $hi = $mid } }
        $mtu = $lo + 28
        & $add 'Taille des paquets (MTU)' $(if ($mtu -lt 1400) { 'warn' } else { 'ok' }) ("$mtu octets$(if ($mtu -ge 1480) { ' : normal pour une fibre ou un ADSL (PPPoE)' } else { ' : réduite (VPN, tunnel) · si certains sites ou Outlook ne chargent pas, baisser la MTU du VPN' })")
    }

    # Chaque serveur DNS séparément. PC du domaine : chaque serveur doit aussi connaître le domaine.
    $dom = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue) | Where-Object PartOfDomain | ForEach-Object Domain
    $dnsParts = @(); $dnsState = 'ok'
    foreach ($s in $main.Dns) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try {
            Resolve-DnsName 'www.microsoft.com' -Server $s -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | Out-Null
            $txt = '{0} : {1:N0} ms' -f $s, $sw.Elapsed.TotalMilliseconds
            if ($dom) {
                try { Resolve-DnsName "_ldap._tcp.dc._msdcs.$dom" -Server $s -Type SRV -DnsOnly -QuickTimeout -ErrorAction Stop | Out-Null }
                catch { $txt += " mais ne connaît pas $dom (DNS public sur un PC du domaine : ouvertures de session lentes, GPO non appliquées)"; $dnsState = 'err' }
            }
            $dnsParts += $txt
        }
        catch { $dnsParts += "$s : ne répond pas"; if ($dnsState -eq 'ok') { $dnsState = 'warn' } }
    }
    if ($main.Dns.Count) { & $add 'Serveurs DNS un par un' $dnsState ($dnsParts -join ' · ') $(if ($dnsState -ne 'ok') { 'DnsRenew' }) }

    # VPN : la plage du réseau local recouvre une route du VPN (192.168.1.x des deux côtés) : serveurs distants injoignables.
    $vpn = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match $vpnPattern })
    if ($vpn.Count) {
        $lanNet = Get-IPv4Network $main.Ip $main.Prefix
        $clash = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $vpn.InterfaceIndex -contains $_.InterfaceIndex -and $_.DestinationPrefix -notin '0.0.0.0/0', '255.255.255.255/32' } | Where-Object {
            $net, $len = $_.DestinationPrefix.Split('/'); $len = [int]$len
            # Routes très larges (0.0.0.0/1 et 128.0.0.0/1 des VPN « tout le trafic ») : pas un conflit de plage.
            if ($len -ge 32 -or $len -lt 8 -or $net -match '^(224|239)\.') { return $false }
            $p = [math]::Min($len, $main.Prefix)
            (Get-IPv4Network $net $p) -eq (Get-IPv4Network $main.Ip $p)
        } | ForEach-Object DestinationPrefix | Sort-Object -Unique)
        & $add 'VPN et réseau local' $(if ($clash.Count) { 'err' } else { 'ok' }) $(
            if ($clash.Count) { "Le réseau local ($(ConvertFrom-IPv4Int $lanNet)/$($main.Prefix)) recouvre des routes du VPN ($($clash -join ', ')) : serveurs du client injoignables. Changer la plage de la box du domicile" }
            else { "VPN $(($vpn | ForEach-Object InterfaceDescription) -join ', ') · aucun recouvrement avec le réseau local" })
    }

    # Débit descendant (8 s) avec mesure de latence pendant le téléchargement, puis débit montant (6 s).
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) XPhare'   # sans User-Agent : réponse 403
    $median = { param($v) $s = @($v | Sort-Object); if ($s.Count) { $s[[int][math]::Floor($s.Count / 2)] } }
    $idle = & $median @(foreach ($i in 1..5) { try { $r = $ping.Send('1.1.1.1', 1000); if ("$($r.Status)" -eq 'Success') { $r.RoundtripTime } } catch { } })
    try {
        $buf = New-Object byte[] 65536
        $bytes = [int64]0
        $tasks = New-Object System.Collections.ArrayList
        $sw = [Diagnostics.Stopwatch]::StartNew(); $lastPing = 0
        # Blocs de 50 Mo (au-delà, le serveur refuse) jusqu'à 8 s.
        for ($i = 0; $i -lt 6 -and $sw.Elapsed.TotalSeconds -lt 8; $i++) {
            $req = [Net.WebRequest]::Create('https://speed.cloudflare.com/__down?bytes=50000000')
            $req.Timeout = 10000; $req.UserAgent = $ua
            # Bloc refusé après d'autres reçus : la mesure s'arrête sur ce qui a été reçu.
            $resp = try { $req.GetResponse() } catch { if ($bytes -gt 5MB) { break }; throw }
            try {
                $stream = $resp.GetResponseStream()
                while ($sw.Elapsed.TotalSeconds -lt 8) {
                    $n = $stream.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $bytes += $n
                    if ($sw.ElapsedMilliseconds - $lastPing -ge 300 -and $sw.ElapsedMilliseconds -gt 1000) { $lastPing = $sw.ElapsedMilliseconds; [void]$tasks.Add((New-Object Net.NetworkInformation.Ping).SendPingAsync('1.1.1.1', 1500)) }
                }
            }
            finally { $resp.Close() }
        }
        $down = $bytes * 8 / $sw.Elapsed.TotalSeconds / 1e6
        if ($tasks.Count) { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks.ToArray(), 3000) }
        $loaded = & $median @($tasks | Where-Object { "$($_.Status)" -eq 'RanToCompletion' -and "$($_.Result.Status)" -eq 'Success' } | ForEach-Object { $_.Result.RoundtripTime })

        $up = $null
        try {
            $total = 40MB
            $req = [Net.HttpWebRequest][Net.WebRequest]::Create('https://speed.cloudflare.com/__up')
            $req.Method = 'POST'; $req.UserAgent = $ua; $req.ContentType = 'application/octet-stream'; $req.AllowWriteStreamBuffering = $false
            $req.ContentLength = $total; $req.Timeout = 15000
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $s = $req.GetRequestStream()
            $sent = [int64]0
            while ($sent -lt $total -and $sw.Elapsed.TotalSeconds -lt 6) { $s.Write($buf, 0, $buf.Length); $sent += $buf.Length }
            $up = $sent * 8 / $sw.Elapsed.TotalSeconds / 1e6
            if ($sent -lt $total) { $req.Abort() } else { $s.Close(); $req.GetResponse().Close() }
        }
        catch { }
        & $add 'Débit Internet' $(if ($down -lt 5 -or ($up -and $up -lt 1)) { 'err' } elseif ($down -lt 20 -or ($up -and $up -lt 5)) { 'warn' } else { 'ok' }) (
            '≈ {0:N0} Mb/s en téléchargement · {1} en envoi (speed.cloudflare.com)' -f $down, $(if ($up) { '≈ {0:N0} Mb/s' -f $up } else { 'non mesuré' }))
        if ($null -ne $idle -and $null -ne $loaded) {
            $extra = $loaded - $idle
            & $add 'Latence pendant un téléchargement' $(if ($extra -gt 250) { 'err' } elseif ($extra -gt 100) { 'warn' } else { 'ok' }) (
                "$idle ms au repos, $loaded ms pendant le téléchargement$(if ($extra -gt 100) { ' · la ligne sature : visios Teams saccadées dès qu''un poste télécharge. Activer la QoS ou SQM de la box, ou augmenter le débit' })")
        }
    }
    catch {
        $why = if ("$($_.Exception.Message)" -match '\(429\)') { 'le serveur de mesure limite les essais rapprochés, réessayer dans quelques minutes' }
               elseif ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        & $add 'Débit Internet' 'warn' "Non mesuré : $why"
    }
    , $rows
}

# Réseau du client : services (Microsoft 365, Teams, domaine, lignes « Réseau » du catalogue) et appareils du réseau local.
function Get-DiagLan {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $main = Get-MainIPv4

    $targets = [ordered]@{
        'login.microsoftonline.com:443' = 'Microsoft 365 · connexion'
        'outlook.office365.com:443'     = 'Microsoft 365 · Outlook'
        'smtp.office365.com:587'        = 'Envoi de mails (SMTP)'
    }
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs.PartOfDomain) {
        $dc = try { [DirectoryServices.ActiveDirectory.Domain]::GetComputerDomain().FindDomainController().Name } catch { $cs.Domain }
        $targets["${dc}:88,389,445"] = 'Contrôleur de domaine (Kerberos, LDAP, partages)'
    }
    foreach ($k in $NetServices.Keys) { $targets[$k] = $NetServices[$k] }
    foreach ($k in $targets.Keys) {
        $h, $ports = $k -split ':', 2
        $res = foreach ($p in "$ports".Split(',') | Where-Object { $_ -match '^\d+$' }) { [pscustomobject]@{ P = [int]$p; Ok = Test-TcpPort $h ([int]$p) 2000 } }
        $bad = @($res | Where-Object { -not $_.Ok })
        & $add $targets[$k] $(if (-not $res) { 'warn' } elseif ($bad.Count -eq @($res).Count) { 'err' } elseif ($bad.Count) { 'warn' } else { 'ok' }) $(
            if (-not $res) { "$k : port manquant (format hôte:port)" }
            else { "$h · " + (($res | ForEach-Object { "port $($_.P) $(if ($_.Ok) { 'ouvert' } else { 'fermé ou filtré' })" }) -join ', ') }) $null 'service-client'
    }

    # Teams : audio et vidéo en UDP 3478 vers le relais Microsoft (requête STUN, réponse attendue).
    $u = New-Object Net.Sockets.UdpClient
    try {
        $u.Client.ReceiveTimeout = 2500
        $msg = [byte[]](@(0, 1, 0, 0, 0x21, 0x12, 0xA4, 0x42) + @(1..12 | ForEach-Object { Get-Random -Maximum 256 }))
        $u.Connect('worldaz.tr.teams.microsoft.com', 3478)
        [void]$u.Send($msg, $msg.Length)
        $ep = New-Object Net.IPEndPoint ([Net.IPAddress]::Any), 0
        $resp = $u.Receive([ref]$ep)
        & $add 'Teams · audio et vidéo (UDP 3478)' $(if ($resp.Length -ge 20 -and $resp[0] -eq 1 -and $resp[1] -eq 1) { 'ok' } else { 'warn' }) 'Le relais média de Teams répond en UDP : appels et visios en direct'
    }
    catch { & $add 'Teams · audio et vidéo (UDP 3478)' 'warn' 'Pas de réponse en UDP 3478 : appels Teams forcés en TCP, de moins bonne qualité · ouvrir UDP 3478 à 3481 sur le pare-feu du client' }
    finally { $u.Close() }

    if (-not $main) { & $add 'Appareils du réseau' 'err' 'Aucune passerelle : réseau local non identifié'; return , $rows }

    # Appareils : ping de chaque adresse (un /24 au plus, celui du PC), puis table ARP pour ceux qui ne répondent pas au ping.
    $prefix = [math]::Max($main.Prefix, 24)
    if ($prefix -gt 30) { & $add 'Appareils du réseau' 'warn' "Réseau /$prefix : pas d'autre appareil à rechercher"; return , $rows }
    $base = Get-IPv4Network $main.Ip $prefix
    $count = [math]::Pow(2, 32 - $prefix) - 2
    $ips = @(1..$count | ForEach-Object { ConvertFrom-IPv4Int ($base + $_) })
    $pings = @{}
    foreach ($ip in $ips) { $pings[$ip] = (New-Object Net.NetworkInformation.Ping).SendPingAsync($ip, 1000) }
    # Une adresse en erreur fait échouer WaitAll (AggregateException) : chaque ping est relu ensuite.
    try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($pings.Values), 4000) } catch { }
    $alive = @{}
    foreach ($ip in $ips) { $t = $pings[$ip]; if ("$($t.Status)" -eq 'RanToCompletion' -and "$($t.Result.Status)" -eq 'Success') { $alive[$ip] = $true } }
    $macs = @{}
    foreach ($nb in Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue) {
        if ($ips -contains $nb.IPAddress -and $nb.LinkLayerAddress -and $nb.LinkLayerAddress -notmatch '^(00-){5}00$|^(FF-){5}FF$' -and "$($nb.State)" -ne 'Unreachable') { $macs[$nb.IPAddress] = $nb.LinkLayerAddress }
    }
    $present = @($ips | Where-Object { $alive[$_] -or $macs[$_] -or $_ -eq $main.Ip })
    $names = @{}; $ports = @{}
    $dnsTasks = @{}; foreach ($ip in $present) { $dnsTasks[$ip] = [Net.Dns]::GetHostEntryAsync($ip) }
    $probe = 80, 443, 445, 9100, 631, 3389, 22, 53, 5000
    $conn = New-Object System.Collections.ArrayList
    foreach ($ip in $present) { foreach ($p in $probe) { $c = New-Object Net.Sockets.TcpClient; [void]$conn.Add([pscustomobject]@{ Ip = $ip; P = $p; C = $c; T = $c.ConnectAsync($ip, $p) }) } }
    try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($conn | ForEach-Object T), 2500) } catch { }
    foreach ($x in $conn) { if ("$($x.T.Status)" -eq 'RanToCompletion' -and $x.C.Connected) { $ports[$x.Ip] = @($ports[$x.Ip]) + $x.P | Where-Object { $_ } }; $x.C.Close() }
    try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($dnsTasks.Values), 3000) } catch { }
    foreach ($ip in $present) { $t = $dnsTasks[$ip]; if ("$($t.Status)" -eq 'RanToCompletion' -and $t.Result.HostName -ne $ip) { $names[$ip] = $t.Result.HostName } }

    $devices = foreach ($ip in $present) {
        $o = @($ports[$ip] | Where-Object { $_ })
        $kind = if ($ip -eq $main.Ip) { 'Ce PC' }
                elseif ($ip -eq $main.Gateway) { 'Box ou routeur (passerelle)' }
                elseif ($o -contains 9100 -or $o -contains 631) { 'Imprimante ou copieur' }
                elseif ($o -contains 5000 -and $o -contains 445) { 'NAS' }
                elseif ($o -contains 445 -and $o -contains 3389) { 'PC ou serveur Windows' }
                elseif ($o -contains 445) { 'Partage de fichiers (PC, NAS ou serveur)' }
                elseif ($o -contains 53) { 'Autre routeur ou box' }
                elseif ($o -contains 22) { 'Équipement réseau ou Linux' }
                elseif ($o -contains 80 -or $o -contains 443) { 'Équipement administrable (borne, switch, caméra…)' }
                elseif ($macs[$ip] -and $macs[$ip] -match '^.[26AEae]') { 'Téléphone ou tablette (adresse MAC aléatoire)' }
                else { 'Appareil' }
        [pscustomobject]@{ Ip = $ip; Name = $names[$ip]; Mac = $macs[$ip]; Ports = $o; Kind = $kind; Ping = [bool]$alive[$ip] }
    }
    $summary = ($devices | Where-Object { $_.Kind -ne 'Ce PC' } | Group-Object Kind | Sort-Object Count -Descending | ForEach-Object { "$($_.Count) × $($_.Name)" }) -join ' · '
    $dhcp = (Get-CimInstance Win32_NetworkAdapterConfiguration -Filter "InterfaceIndex=$($main.Index)" -ErrorAction SilentlyContinue).DHCPServer
    $rogue = @($devices | Where-Object { $_.Kind -eq 'Autre routeur ou box' })
    & $add 'Appareils du réseau' $(if ($rogue.Count) { 'warn' } else { 'ok' }) (
        "$(@($devices).Count) appareil(s) sur $(ConvertFrom-IPv4Int $base)/$prefix · $summary$(if ($dhcp) { " · serveur DHCP : $dhcp" })$(if ($rogue.Count) { " · autre routeur ou box ($(($rogue | ForEach-Object Ip) -join ', ')) : possible second serveur DHCP, cause classique de coupures et d'adresses incohérentes" })")
    foreach ($d in $devices | Sort-Object { ConvertTo-IPv4Int $_.Ip }) {
        & $add "$($d.Ip)$(if ($d.Name) { " · $($d.Name)" })" 'ok' (
            "$($d.Kind)$(if ($d.Ports.Count) { " · ports $($d.Ports -join ', ')" })$(if ($d.Mac) { " · MAC $($d.Mac)" })$(if (-not $d.Ping -and $d.Kind -ne 'Ce PC') { ' · ne répond pas au ping' })") $null 'appareil'
    }
    , $rows
}

function Get-DiagUpdates {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    # Codes d'erreur fréquents de Windows Update, et ce qu'ils veulent dire (table commune avec la recherche).
    $codes = @{}; foreach ($e in (Get-KnownErrorCodes).GetEnumerator()) { $codes[$e.Key] = $e.Value.Text }

    $off = @(foreach ($n in 'wuauserv', 'bits', 'UsoSvc', 'cryptsvc') { $s = Get-Service $n -ErrorAction SilentlyContinue; if ($s -and "$($s.StartType)" -eq 'Disabled') { $s.DisplayName } })
    if ($off.Count) { & $add 'Services de mise à jour' 'err' "Désactivé(s) : $($off -join ', ') · plus aucune mise à jour possible" 'WuReset' }
    else { & $add 'Services de mise à jour' 'ok' 'Windows Update, BITS, orchestrateur et chiffrement actifs' }

    $pol = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
    $au = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue
    $ux = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction SilentlyContinue
    $parts = @(); $state = 'ok'
    if ($pol.WUServer -and $au.UseWUServer -eq 1) { $parts += "géré par le serveur WSUS $($pol.WUServer)" }
    if ($au.NoAutoUpdate -eq 1) { $state = 'warn'; $parts += 'mises à jour automatiques désactivées par une stratégie' }
    if ($pol.DisableWindowsUpdateAccess -eq 1) { $state = 'warn'; $parts += 'accès à Windows Update bloqué par une stratégie' }
    $pause = try { if ($ux.PauseUpdatesExpiryTime) { [datetime]$ux.PauseUpdatesExpiryTime } } catch { $null }
    if ($pause -and $pause -gt (Get-Date)) { $state = 'warn'; $parts += 'en pause jusqu''au {0:dd/MM/yyyy}' -f $pause }
    if ($pol.TargetReleaseVersionInfo) { $parts += "version figée sur $("$($pol.ProductVersion) $($pol.TargetReleaseVersionInfo)".Trim()) par une stratégie" }
    & $add 'Réglages de Windows Update' $state $(if ($parts.Count) { $parts -join ' · ' } else { 'Réglages par défaut : mises à jour automatiques depuis Microsoft' })

    try {
        $res = (New-Object -ComObject Microsoft.Update.AutoUpdate).Results
        $search = $res.LastSearchSuccessDate; $inst = $res.LastInstallationSuccessDate
        $sDays = if ($search) { ((Get-Date) - $search).TotalDays } else { 999 }
        $iDays = if ($inst) { ((Get-Date) - $inst).TotalDays } else { 999 }
        & $add 'Dernière recherche et installation' $(if ($sDays -gt 14 -or $iDays -gt 60) { 'err' } elseif ($sDays -gt 7 -or $iDays -gt 35) { 'warn' } else { 'ok' }) (
            'recherche réussie {0} · installation réussie {1}' -f $(if ($search) { '{0:dd/MM/yyyy}' -f $search } else { 'jamais' }), $(if ($inst) { '{0:dd/MM/yyyy}' -f $inst } else { 'jamais' }))
    }
    catch { & $add 'Dernière recherche et installation' 'warn' "Illisible : Windows Update ne répond pas ($($_.Exception.Message))" 'WuReset' }

    # Historique : échecs des 60 derniers jours, sans ceux réinstallés avec succès depuis.
    try {
        $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
        $count = $searcher.GetTotalHistoryCount()
        $hist = @($(if ($count) { $searcher.QueryHistory(0, [math]::Min($count, 300)) }) | Where-Object { $_.Operation -eq 1 -and $_.Date -gt (Get-Date).AddDays(-60) })
        $kb = { param($t) if ($t -match 'KB\d+') { $Matches[0] } else { $t } }
        $okKb = @($hist | Where-Object { $_.ResultCode -in 2, 3 } | ForEach-Object { & $kb $_.Title })
        $failed = @($hist | Where-Object { $_.ResultCode -in 4, 5 -and $okKb -notcontains (& $kb $_.Title) })
        if ($failed.Count) {
            $list = $failed | Group-Object { & $kb $_.Title } | Select-Object -First 5 | ForEach-Object {
                $hex = '{0:X8}' -f $_.Group[0].HResult
                "$($_.Name) · 0x$hex$(if ($codes[$hex]) { " : $($codes[$hex])" }) ($($_.Count) échec(s), dernier le $('{0:dd/MM}' -f $_.Group[0].Date))"
            }
            & $add 'Mises à jour en échec · 60 jours' 'err' ($list -join ' · ') 'WuReset'
        }
        else { & $add 'Mises à jour en échec · 60 jours' 'ok' "Aucune ($($hist.Count) installation(s) réussie(s) ou en cours)" }
    }
    catch { & $add 'Mises à jour en échec · 60 jours' 'warn' "Historique illisible : $($_.Exception.Message)" }

    $sys = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
    $free = if ($sys) { $sys.FreeSpace / 1GB } else { -1 }
    if ($free -lt 0) { & $add 'Place pour les mises à jour' 'warn' "Lecteur $env:SystemDrive illisible (WMI)" }
    else { & $add 'Place pour les mises à jour' $(if ($free -lt 10) { 'err' } elseif ($free -lt 20) { 'warn' } else { 'ok' }) (
        ('{0:N0} Go libres sur ' + $env:SystemDrive + '{1}') -f $free, $(if ($free -lt 20) { ' · une mise à jour de version demande 20 Go, une mise à jour mensuelle 10 Go' })) $(if ($free -lt 20) { 'DiskClean' }) }
    , $rows
}

