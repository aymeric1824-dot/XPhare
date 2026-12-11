#region Surveillance du réseau
# Surveillance continue, jusqu'à 24 h, de plusieurs cibles au choix : une mesure par seconde et par cible (ping ; connexion
# TCP pour une cible « nom:port », utile pour les sites qui ne répondent pas au ping comme Microsoft 365 ; résolution DNS).
# Les mesures tournent dans un moteur à part (espace d'exécution séparé) : la fenêtre ne bloque pas l'outil, elle se
# ferme ou s'arrête quand on veut. En plus : débit de ce poste, débit total de la ligne lu sur la box (UPnP) quand elle
# le permet, signal et borne Wi-Fi, inventaire des appareils du réseau local. Mesures brutes écrites au fil de l'eau
# (Reseau_*.csv, journaux) ; rapport HTML écrit à la fin, ouvert seulement par le bouton (fenêtre ou diagnostic).
# Limite : depuis un poste branché sur un switch, le trafic des autres appareils ne passe pas par lui. L'analyse dit
# quand un autre appareil sature la ligne (latence haute alors que ce poste ne consomme presque rien, débit de la box),
# et liste les appareils présents ; nommer le coupable demande l'interface de la box ou un switch administrable.
$NetMonMaxMinutes = 1440
$NetPresetTargets = [ordered]@{
    Inet1  = @('Internet · 1.1.1.1 (Cloudflare)', '1.1.1.1', 0)
    Inet2  = @('Internet · 8.8.8.8 (Google)', '8.8.8.8', 0)
    M365   = @('Microsoft 365 · outlook.office365.com', 'outlook.office365.com', 443)
    Teams  = @('Teams · teams.microsoft.com', 'teams.microsoft.com', 443)
    Google = @('Site web · www.google.com', 'www.google.com', 443)
}
# Ports sondés pour deviner le type d'un appareil du réseau local.
$LanProbePorts = 445, 3389, 9100, 631, 8009, 62078, 5000, 554, 80, 443

function Show-NetMonitor {
    # Surveillance pas encore conclue (rapport, fin de veille) : la même fenêtre est reprise, pas de seconde surveillance.
    if ($script:Mon -and -not $script:Mon.Completed) { $script:Mon.Dialog.WindowState = 'Normal'; [void]$script:Mon.Dialog.Activate(); return }
    $main = Get-MainIPv4
    if (-not $main) { [void](Show-XMessage 'Aucune connexion avec une passerelle : rien à surveiller.' 'XPhare · Surveillance du réseau' 'OK' 'Warning'); return }
    $mk = { param($k, $l, $d, $c) [pscustomobject]@{ Key = $k; Label = $l; Detail = $d; Checked = $c; Enabled = $true } }
    $choices = @((& $mk 'Box' "Box ou routeur · $($main.Gateway)" 'réseau local : Wi-Fi, câble, box' $true),
                 (& $mk 'Dns' "DNS · $($main.Dns -join ', ')" 'résolution des noms' $true))
    foreach ($k in $NetPresetTargets.Keys) { $p = $NetPresetTargets[$k]; $choices += & $mk $k $p[0] $(if ($p[2]) { "connexion sur le port $($p[2]) (pas de ping)" } else { 'ping' }) ($k -in 'Inet1', 'M365') }
    foreach ($k in $NetServices.Keys) { $choices += & $mk "Svc:$k" "Client · $($NetServices[$k])" "$k (catalogue)" $true }
    $durations = @((& $mk 'D15' '15 minutes' 'vérification rapide' $false), (& $mk 'D60' '1 heure' 'coupures fréquentes' $true), (& $mk 'D240' '4 heures' 'une demi-journée' $false),
                   (& $mk 'D480' '8 heures' 'une journée de travail' $false), (& $mk 'D1440' '24 heures' 'coupures rares, la nuit comprise' $false),
                   (& $mk 'DStop' 'Jusqu''à l''arrêt' 'bouton ARRÊTER, 24 heures au plus' $false))
    $options = @((& $mk 'OptLan' 'Appareils du réseau local' 'inventaire au départ (nom, type probable), puis suivi toutes les 5 min' $true),
                 (& $mk 'OptBox' 'Débit total de la ligne (box)' 'lu sur la box quand elle le permet (UPnP) : savoir si un autre appareil sature la ligne' $true),
                 (& $mk 'OptSpeed' 'Test de débit au départ' 'télécharge jusqu''à 25 Mo (10 s au plus) : capacité réelle de la ligne' $false))
    $r = Show-ChoiceDialog 'Surveillance du réseau' 'Une mesure par seconde vers chaque cible. La fenêtre ne bloque pas l''outil ; arrêt possible à tout moment. Le rapport s''ouvre par un bouton.' @(
        @{ Header = 'Cibles'; Choices = $choices }
        @{ Header = 'Durée'; Single = $true; Choices = $durations }
        @{ Header = 'Analyse'; Choices = $options })
    if (-not $r) { return }
    $extra = "$(Show-XInput 'Autres cibles, séparées par des virgules : nom ou adresse IP (ping), ou nom:port (connexion, ex. srv-rds:3389, intranet.client.fr:443). Laisser vide sinon.' 'XPhare · Surveillance du réseau' '')".Trim()

    $new = { param($k, $l, $h, $port, $dns) New-NetTarget $k $l $h $port $dns }
    $targets = @()
    if ($r.Box) { $targets += & $new 'Box' "Box ou routeur · $($main.Gateway)" $main.Gateway 0 $false }
    if ($r.Dns) { $targets += & $new 'Dns' "DNS · $($main.Dns -join ', ')" $null 0 $true }
    foreach ($k in $NetPresetTargets.Keys) { if ($r[$k]) { $p = $NetPresetTargets[$k]; $targets += & $new $k $p[0] $p[1] $p[2] $false } }
    foreach ($k in $NetServices.Keys) {
        if (-not $r["Svc:$k"]) { continue }
        $h, $ports = "$k".Split(':', 2)
        $port = @("$ports".Split(',') | Where-Object { $_ -match '^\d+$' })[0]
        $targets += & $new "Svc:$k" "Client · $($NetServices[$k])" $h $(if ($port) { $port } else { 0 }) $false
    }
    $n = 0
    $bad = @($extra.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and ($_ -notmatch '^[A-Za-z0-9.\-]+(:\d{1,5})?$' -or ($_ -match ':(\d+)$' -and [int]$Matches[1] -notin 1..65535)) })
    if ($bad.Count) { [void](Show-XMessage "Cible non comprise : $($bad -join ', ')`n`nÉcrire un nom ou une adresse, avec un port de 1 à 65535 si besoin (exemple : srv-rds:3389), sans http:// ni chemin." 'XPhare · Surveillance du réseau' 'OK' 'Warning'); return }
    foreach ($e in @($extra.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $n++
        if ($e -match '^(.+):(\d{1,5})$') { $targets += & $new "Extra$n" "Cible · $e" $Matches[1] $Matches[2] $false }
        else { $targets += & $new "Extra$n" "Cible · $e" $e 0 $false }
    }
    if (-not $targets.Count) { [void](Show-XMessage 'Aucune cible cochée ni saisie : rien à surveiller.' 'XPhare · Surveillance du réseau' 'OK' 'Warning'); return }
    $dur = @('D15', 'D60', 'D240', 'D480', 'D1440', 'DStop' | Where-Object { $r[$_] })[0]
    $minutes = switch ($dur) { 'D15' { 15 } 'D240' { 240 } 'D480' { 480 } { $_ -in 'D1440', 'DStop' } { $NetMonMaxMinutes } default { 60 } }
    Start-NetMonitor $targets $minutes ($dur -eq 'DStop') @{ Lan = [bool]$r.OptLan; Box = [bool]$r.OptBox; Speed = [bool]$r.OptSpeed } $main
}

# Une cible : nom affiché, hôte, port (0 = ping), DNS ; mesures et résumés remplis par le moteur.
function New-NetTarget([string]$Key, [string]$Label, [string]$HostName, [int]$Port, [bool]$Dns) {
    [hashtable]::Synchronized(@{ Key = $Key; Label = $Label; Host = $HostName; Port = $Port; Dns = $Dns
        Recent = New-Object System.Collections.Generic.List[int]; Hist = New-Object int[] 2001; Buf = New-Object System.Collections.Generic.List[int]
        Buckets = New-Object System.Collections.ArrayList; Outages = New-Object System.Collections.ArrayList
        Ok = 0; Lost = 0; Sum = 0.0; Max = 0; JitSum = 0.0; JitN = 0; Prev = -1; Run = 0; Down = $null; Last = $null })
}

# Lance le moteur (et l'inventaire du réseau local) puis ouvre la fenêtre de suivi, sans bloquer l'outil.
function Start-NetMonitor($Targets, [int]$Minutes, [bool]$UntilStop, $Options, $Main) {
    $stamp = '{0:yyyyMMdd_HHmmss}' -f (Get-Date)
    $base = Join-Path $LogDir "Reseau_$($env:COMPUTERNAME)_$stamp"
    $sh = [hashtable]::Synchronized(@{
        Stop = $false; Done = $false; Error = $null; Begin = Get-Date; Until = (Get-Date).AddMinutes($Minutes); UntilStop = $UntilStop
        Targets = @($Targets); Main = $Main; Options = $Options; Csv = "$base.csv"; Html = "$base.html"; Lock = New-Object object
        Events = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
        Traffic = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
        Wifi = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
        Devices = [hashtable]::Synchronized(@{}); LanState = $(if ($Options.Lan) { 'inventaire en cours…' } else { 'non demandé' }); LanDone = -not $Options.Lan
        Box = [hashtable]::Synchronized(@{ State = $(if ($Options.Box) { 'recherche…' } else { 'non demandé' }); Upnp = $null; MaxDown = 0; MaxUp = 0; Name = '' })
        Speed = $null; SpeedState = $(if ($Options.Speed) { 'en cours…' } else { 'non demandé' }); Wireless = $false
        Ports = @($LanProbePorts) })
    $engines = @()
    foreach ($code in @($NetMonEngine) + @(if ($Options.Lan) { $NetLanEngine })) {
        $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
        $rs.SessionStateProxy.SetVariable('Shared', $sh)
        $ps = [powershell]::Create(); $ps.Runspace = $rs; # Fonction commune recopiée : ce moteur tourne dans un espace vide.
        [void]$ps.AddScript("function Get-NetshLines {`n${function:Get-NetshLines}`n}`n$code")
        $engines += @{ PS = $ps; RS = $rs; H = $ps.BeginInvoke() }
    }
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Surveillance du réseau" Width="1040" Height="860" WindowStartupLocation="CenterOwner" ResizeMode="CanResizeWithGrip"
        Background="#0E0E10" Foreground="#F4F4F6" FontFamily="Arial">
  <Grid Margin="26,20">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel>
      <StackPanel Orientation="Horizontal"><TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/><TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/></StackPanel>
      <TextBlock Text="Surveillance du réseau" FontSize="22" FontWeight="Bold" Margin="0,10,0,0"/>
      <TextBlock Name="Info" FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,12" TextWrapping="Wrap"/>
    </StackPanel>
    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
      <StackPanel>
        <StackPanel Name="Rows"/>
        <Border Margin="0,4,0,8" Padding="12,8" CornerRadius="8" Background="#131316" BorderBrush="#24242A" BorderThickness="1">
          <StackPanel>
            <TextBlock Text="Ligne et réseau local" FontWeight="Bold" FontSize="12.5"/>
            <TextBlock Name="LineText" FontFamily="Consolas" FontSize="10.5" Foreground="#8A8A94" Margin="0,4,0,0" TextWrapping="Wrap"/>
            <TextBlock Name="WifiText" FontFamily="Consolas" FontSize="10.5" Foreground="#8A8A94" Margin="0,3,0,0" TextWrapping="Wrap"/>
            <TextBlock Name="LanText" FontFamily="Consolas" FontSize="10.5" Foreground="#8A8A94" Margin="0,3,0,0" TextWrapping="Wrap"/>
          </StackPanel>
        </Border>
        <TextBlock Text="COUPURES ET ÉVÉNEMENTS" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0" Margin="0,8,0,6"/>
        <TextBox Name="Events" Height="130" IsReadOnly="True" Background="#131316" Foreground="#C8C8CE" BorderBrush="#24242A" FontFamily="Consolas" FontSize="11" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" Padding="6"/>
      </StackPanel>
    </ScrollViewer>
    <Grid Grid.Row="2" Margin="0,16,0,0">
      <TextBlock Name="Verdict" FontSize="13" FontWeight="Bold" TextWrapping="Wrap" Margin="0,0,330,0" VerticalAlignment="Center"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button Name="Report" Style="{DynamicResource XGhost}" Margin="0,0,10,0" ToolTip="Écrit le rapport détaillé avec les mesures faites jusqu'ici et l'ouvre dans le navigateur"><TextBlock Text="OUVRIR LE RAPPORT"/></Button>
        <Button Name="Stop" Style="{DynamicResource XPrimary}"><TextBlock Name="StopText" Text="ARRÊTER"/></Button>
      </StackPanel>
    </Grid>
  </Grid>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $ui = @{}
    foreach ($t in $sh.Targets) {
        $row = New-Xaml @"
<Border XMLNS Margin="0,0,0,8" Padding="12,8" CornerRadius="8" Background="#131316" BorderBrush="#24242A" BorderThickness="1">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="300"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <StackPanel VerticalAlignment="Center" Margin="0,0,12,0">
      <TextBlock Text="$(ConvertTo-XmlText $t.Label)" FontWeight="Bold" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
      <TextBlock Name="Stats" FontFamily="Consolas" FontSize="10.5" Foreground="#8A8A94" Margin="0,3,0,0" TextWrapping="Wrap" Text="mesure…"/>
    </StackPanel>
    <Canvas Name="Chart" Grid.Column="1" Height="40" ClipToBounds="True" Background="#0B0B0D"/>
  </Grid>
</Border>
"@
        $ui[$t.Key] = @{ Stats = $row.FindName('Stats'); Canvas = $row.FindName('Chart') }
        [void]$dlg.FindName('Rows').Children.Add($row)
    }
    $script:Mon = @{ Shared = $sh; Engines = $engines; Dialog = $dlg; Ui = $ui; EventIndex = 0; Completed = $false
                     Brush = @{ Ok = (Get-Brush '#3FB950'); Slow = (Get-Brush '#E3A008'); Lost = (Get-Brush '#FF4D40') } }
    $dlg.FindName('Info').Text = "$(if ($UntilStop) { 'Jusqu''à l''arrêt (24 h au plus)' } else { Format-Duration ($Minutes * 60) }) · une mesure par seconde et par cible · barres : temps de réponse (vert < 100 ms, orange au-delà), rouge = pas de réponse. Le PC ne se met pas en veille. Mesures brutes : $(Split-Path -Leaf $sh.Csv)"
    $tm = New-Object Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromSeconds(1)
    $tm.Add_Tick({ try { Update-NetMonitor } catch { Write-Log "Surveillance du réseau : $($_.Exception.Message) · ligne $($_.InvocationInfo.ScriptLineNumber)" 'ERROR' } })
    $script:Mon.Timer = $tm
    # Gestionnaires liés à leur fenêtre : une ancienne fenêtre restée ouverte n'agit pas sur la surveillance suivante.
    $dlg.FindName('Stop').Add_Click({
        param($s)
        $w = [Windows.Window]::GetWindow($s)
        if ($w -ne $script:Mon.Dialog -or $script:Mon.Shared.Done) { $w.Close(); return }
        $script:Mon.Shared.Stop = $true
        $script:Mon.Dialog.FindName('StopText').Text = 'ARRÊT…'
    })
    $dlg.FindName('Report').Add_Click({
        param($s)
        $w = [Windows.Window]::GetWindow($s)
        if ($w -eq $script:Mon.Dialog) { Open-NetMonReport; return }
        if ($w.Tag -and (Test-Path -LiteralPath $w.Tag)) { Start-Process $w.Tag } else { Show-Toast 'Rapport de cette surveillance introuvable' 'err' }
    })
    $dlg.Add_Closing({
        param($s, $e)
        if ($s -ne $script:Mon.Dialog -or $script:Mon.Shared.Done) { return }
        $a = Show-XMessage "La surveillance du réseau est en cours.`n`nL'arrêter maintenant ? Les mesures déjà faites sont gardées et le rapport est écrit." 'XPhare · Surveillance du réseau' 'YesNo' 'Question'
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        $script:Mon.Shared.Stop = $true
    })
    # Petit écran (1366 x 768) : fenêtre bornée à la zone de travail, boutons du bas visibles.
    $wa = [Windows.SystemParameters]::WorkArea
    $dlg.Height = [math]::Min($dlg.Height, $wa.Height); $dlg.Width = [math]::Min($dlg.Width, $wa.Width)
    $dlg.Owner = $Window
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    $script:DiagResults['Monitor'] = @{ Label = 'Surveillance du réseau · en cours'; Time = $sh.Begin
        Rows = @([pscustomobject]@{ Label = 'En cours'; State = 'warn'; Detail = "$($sh.Targets.Count) cible(s), fenêtre « Surveillance du réseau »"; Fix = $null }) }
    Write-Log "Surveillance du réseau : $(if ($UntilStop) { 'jusqu''à l''arrêt' } else { Format-Duration ($Minutes * 60) }) · $(($sh.Targets | ForEach-Object Label) -join ' · ')"
    Set-KeepAwake $true
    $tm.Start()
    $dlg.Show()
    Update-NetMonitor
}

# Moteur de mesure (espace d'exécution séparé, variable $Shared). Autonome : aucune fonction de l'outil.
$NetMonEngine = {
    $S = $Shared
    $evt = { param([string]$Text) [void]$S.Events.Add(@{ T = Get-Date; Text = $Text }) }
    $enc = New-Object Text.UTF8Encoding $true
    # UPnP : service « compteurs WAN » de la box, découvert par SSDP.
    $soap = { param($U, [string]$Action)
        $body = "<?xml version=`"1.0`"?><s:Envelope xmlns:s=`"http://schemas.xmlsoap.org/soap/envelope/`" s:encodingStyle=`"http://schemas.xmlsoap.org/soap/encoding/`"><s:Body><u:$Action xmlns:u=`"$($U.Type)`"/></s:Body></s:Envelope>"
        $req = [Net.HttpWebRequest]::Create($U.Url); $req.Method = 'POST'; $req.Timeout = 3000; $req.ContentType = 'text/xml; charset="utf-8"'
        $req.Headers.Add('SOAPACTION', "`"$($U.Type)#$Action`"")
        $b = [Text.Encoding]::UTF8.GetBytes($body); $st = $req.GetRequestStream(); $st.Write($b, 0, $b.Length); $st.Close()
        $resp = $req.GetResponse(); try { $txt = (New-Object IO.StreamReader $resp.GetResponseStream()).ReadToEnd() } finally { $resp.Close() }
        $x = [xml]$txt; $out = @{}
        foreach ($n in $x.SelectNodes("//*[starts-with(local-name(), 'New')]")) { $out[$n.LocalName] = $n.InnerText }
        $out }
    try {
        $csvHead = 'Heure;Cible;Millisecondes'
        [IO.File]::WriteAllText($S.Csv, "$csvHead`r`n", $enc)
        $nic = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { @($_.GetIPProperties().UnicastAddresses | Where-Object { "$($_.Address)" -eq $S.Main.Ip }).Count } | Select-Object -First 1
        $S.Wireless = $nic -and "$($nic.NetworkInterfaceType)" -eq 'Wireless80211'
        $S.Nic = if ($nic) { "$($nic.Name) · $($nic.Description) · $([math]::Round($nic.Speed / 1e6)) Mb/s" } else { '' }

        if ($S.Options.Box) {
            try {
                $u = New-Object Net.Sockets.UdpClient 0
                $u.Client.ReceiveTimeout = 1200
                $msg = "M-SEARCH * HTTP/1.1`r`nHOST: 239.255.255.250:1900`r`nMAN: `"ssdp:discover`"`r`nMX: 2`r`nST: urn:schemas-upnp-org:service:WANCommonInterfaceConfig:1`r`n`r`n"
                $b = [Text.Encoding]::ASCII.GetBytes($msg)
                [void]$u.Send($b, $b.Length, '239.255.255.250', 1900); [void]$u.Send($b, $b.Length, '239.255.255.250', 1900)
                $locs = @(); $end = (Get-Date).AddSeconds(3)
                while ((Get-Date) -lt $end) {
                    try { $ep = New-Object Net.IPEndPoint ([Net.IPAddress]::Any), 0; $resp = $u.Receive([ref]$ep); if ([Text.Encoding]::ASCII.GetString($resp) -match '(?im)^LOCATION:\s*(\S+)') { $locs += $Matches[1] } }
                    catch { break }
                }
                $u.Close()
                # Réponse d'un appareil quelconque du réseau : seulement une adresse http:// privée du réseau local,
                # lue en 5 s au plus et 256 Ko au plus ; le service de la box doit rester sur la même adresse.
                $isLocal = { param([Uri]$U)
                    $ip = $null
                    $U -and $U.Scheme -eq 'http' -and [Net.IPAddress]::TryParse($U.Host, [ref]$ip) -and $ip.AddressFamily -eq 'InterNetwork' -and
                        "$ip" -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.)' }
                foreach ($loc in @($locs | Select-Object -Unique)) {
                    try {
                        $uri = $null; if (-not [Uri]::TryCreate($loc, 'Absolute', [ref]$uri) -or -not (& $isLocal $uri)) { continue }
                        $req = [Net.HttpWebRequest]::Create($uri); $req.Timeout = 5000; $req.ReadWriteTimeout = 5000; $req.AllowAutoRedirect = $false
                        $resp = $req.GetResponse()
                        try {
                            $rd = New-Object IO.StreamReader $resp.GetResponseStream(); $buf = New-Object char[] 262144
                            $got = $rd.ReadBlock($buf, 0, $buf.Length); $txt = [string]::new($buf, 0, $got)
                        }
                        finally { $resp.Close() }
                        $x = [xml]$txt
                        $svc = @($x.SelectNodes("//*[local-name()='service']") | Where-Object { "$($_.serviceType)" -like '*WANCommonInterfaceConfig*' })[0]
                        if (-not $svc) { continue }
                        $ctl = New-Object Uri $uri, "$($svc.controlURL)"
                        if ($ctl.Host -ne $uri.Host -or -not (& $isLocal $ctl)) { continue }
                        $S.Box.Upnp = @{ Url = $ctl.AbsoluteUri; Type = "$($svc.serviceType)" }
                        $S.Box.Name = "$(@($x.SelectNodes("//*[local-name()='friendlyName']"))[0].InnerText)"
                        break
                    } catch { }
                }
                if ($S.Box.Upnp) {
                    try { $l = & $soap $S.Box.Upnp 'GetCommonLinkProperties'; $S.Box.MaxDown = [double]$l.NewLayer1DownstreamMaxBitRate / 1e6; $S.Box.MaxUp = [double]$l.NewLayer1UpstreamMaxBitRate / 1e6 } catch { }
                    $S.Box.State = "box $($S.Box.Name) lue par UPnP$(if ($S.Box.MaxDown) { ' · débit annoncé {0:N0} / {1:N0} Mb/s' -f $S.Box.MaxDown, $S.Box.MaxUp })"
                    & $evt "Box : compteurs de la ligne lisibles ($($S.Box.Name))"
                }
                else { $S.Box.State = 'la box ne donne pas ses compteurs (UPnP absent ou désactivé) : débit de ce poste seulement' }
            } catch { $S.Box.State = "box non lue : $($_.Exception.Message)" }
        }

        if ($S.Options.Speed) {
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $req = [Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__down?bytes=25000000'); $req.Timeout = 15000
                $resp = $req.GetResponse(); $st = $resp.GetResponseStream(); $buf = New-Object byte[] 65536; $got = 0
                $sw = [Diagnostics.Stopwatch]::StartNew()
                while ($sw.Elapsed.TotalSeconds -lt 10 -and ($n = $st.Read($buf, 0, $buf.Length)) -gt 0) { $got += $n }
                $resp.Close()
                $S.Speed = [math]::Round($got * 8 / 1e6 / [math]::Max(0.5, $sw.Elapsed.TotalSeconds), 1)
                $S.SpeedState = '{0} Mb/s en réception ({1:N1} Mo en {2:N1} s)' -f $S.Speed, ($got / 1MB), $sw.Elapsed.TotalSeconds
                & $evt "Test de débit : $($S.Speed) Mb/s en réception"
            } catch { $S.SpeedState = "échec : $($_.Exception.Message)" }
        }

        $csvBuf = New-Object Text.StringBuilder
        $lastNic = $null; $lastLine = $null
        $nextTraffic = (Get-Date).AddSeconds(10); $nextWifi = Get-Date; $nextArp = (Get-Date).AddMinutes(5); $bucketEnd = (Get-Date).AddSeconds(10)
        $lastBssid = $null; $wifiDown = $false
        # Chaque cible a son propre rythme : une mesure lancée chaque seconde, même si la précédente attend encore
        # (une cible injoignable ne ralentit pas les autres). Sans réponse en 2 s : mesure perdue.
        $pend = @{}; foreach ($t in $S.Targets) { $pend[$t.Key] = New-Object System.Collections.ArrayList }
        $nextTick = Get-Date
        # Une mesure terminée : statistiques, coupures, ligne du CSV (« heure;cible;ms » ou « perdu »).
        $record = { param($t, [datetime]$At, [int]$ms)
            # Verrou tenu par la fenêtre (rapport en cours d'écriture) : mesures du moment ni réponses ni pertes.
            $wait = [Diagnostics.Stopwatch]::StartNew()
            [Threading.Monitor]::Enter($S.Lock)
            if ($wait.ElapsedMilliseconds -gt 300) { $S.LockStall = $true }
            try {
                $t.Recent.Add($ms); if ($t.Recent.Count -gt 1200) { $t.Recent.RemoveRange(0, 600) }
                $t.Buf.Add($ms)
            } finally { [Threading.Monitor]::Exit($S.Lock) }
            if ($ms -lt 0) {
                $t.Lost++; $t.Run++
                if ($t.Run -eq 1) { $t.Down = $At }
                if ($t.Run -eq 2) { & $evt ('{0} : ne répond plus' -f $t.Label) }
            }
            else {
                if ($t.Run -ge 2) { $sec = [math]::Max(1, [int]($At - $t.Down).TotalSeconds); [Threading.Monitor]::Enter($S.Lock); try { [void]$t.Outages.Add(@{ From = $t.Down; Sec = $sec }) } finally { [Threading.Monitor]::Exit($S.Lock) }; & $evt ('{0} : de retour après {1} s de coupure' -f $t.Label, $sec) }
                $t.Run = 0; $t.Down = $null
                $t.Ok++; $t.Sum += $ms; $t.Last = $ms
                if ($ms -gt $t.Max) { $t.Max = $ms }
                $t.Hist[[math]::Min(2000, $ms)]++
                if ($t.Prev -ge 0) { $t.JitSum += [math]::Abs($ms - $t.Prev); $t.JitN++ }
                $t.Prev = $ms
            }
            [void]$csvBuf.Append(('{0:yyyy-MM-dd HH:mm:ss};{1};{2}' -f $At, ($t.Label -replace ';', ','), $(if ($ms -lt 0) { 'perdu' } else { $ms })) + "`r`n")
        }
        while (-not $S.Stop -and (Get-Date) -lt $S.Until) {
            $now = Get-Date
            if ($now -ge $nextTick) {
                $nextTick = $nextTick.AddSeconds(1); if ($nextTick -lt $now) { $nextTick = $now.AddSeconds(1) }
                foreach ($t in $S.Targets) {
                    if ($pend[$t.Key].Count -ge 3) { continue }   # cible bloquée : pas d'empilement, les mesures en cours finiront perdues
                    $o = @{ At = $now; Sw = [Diagnostics.Stopwatch]::StartNew(); Task = $null; C = $null }
                    try {
                        if ($t.Dns) { $o.Task = [Net.Dns]::GetHostAddressesAsync("xphare-$([guid]::NewGuid().ToString('N').Substring(0, 12)).msftconnecttest.com") }
                        elseif ($t.Port) { $o.C = New-Object Net.Sockets.TcpClient; $o.Task = $o.C.ConnectAsync($t.Host, $t.Port) }
                        else { $o.C = New-Object Net.NetworkInformation.Ping; $o.Task = $o.C.SendPingAsync($t.Host, 2000) }
                    } catch { $o.Task = $null }
                    [void]$pend[$t.Key].Add($o)
                }
            }
            # Boucle bloquée (UPnP, netsh, table ARP) : les mesures en cours ne sont pas comptées (ni réponse ni perte),
            # sinon chaque blocage de plus de 2 s se lirait comme une coupure sur toutes les cibles.
            if ($loopAt -and ((Get-Date) - $loopAt).TotalMilliseconds -gt 300) { foreach ($t in $S.Targets) { foreach ($o in $pend[$t.Key]) { $o.Skip = $true } } }
            # Réponses arrivées (relevées à 20 ms près) ou mesures sans réponse depuis 2 s ; enregistrées dans l'ordre
            # de départ (une perte lancée avant une réponse reste avant elle : coupures et durées justes).
            foreach ($t in $S.Targets) {
                $list = $pend[$t.Key]
                for ($i = 0; $i -lt $list.Count; $i++) {
                    $o = $list[$i]
                    if ($o.Done) { continue }
                    $el = $o.Sw.ElapsedMilliseconds
                    $doneNow = $o.Task -and $o.Task.IsCompleted
                    if (-not $doneNow -and $el -lt 2000 -and $o.Task) { continue }
                    $ms = -1
                    if ($doneNow -and $el -le 2000) {
                        $state = "$($o.Task.Status)"
                        if ($t.Dns) {
                            # Nom inventé : « introuvable » prouve que le serveur DNS a répondu ; une autre erreur, non.
                            if ($state -eq 'RanToCompletion') { $ms = [int]$el }
                            else { $ex = $o.Task.Exception.InnerException; if ($ex -is [Net.Sockets.SocketException] -and "$($ex.SocketErrorCode)" -eq 'HostNotFound') { $ms = [int]$el } }
                        }
                        elseif ($t.Port) { if ($state -eq 'RanToCompletion' -and $o.C.Connected) { $ms = [int]$el } }
                        elseif ($state -eq 'RanToCompletion' -and "$($o.Task.Result.Status)" -eq 'Success') { $ms = [int]$o.Task.Result.RoundtripTime }
                    }
                    if ($o.Task -and $o.Task.IsFaulted) { $null = $o.Task.Exception }   # erreur lue : pas d'alerte .NET plus tard
                    try { if ($o.C) { $o.C.Dispose() } } catch { }
                    if ($S.LockStall -or $stallPass) { $o.Skip = $true }
                    $o.Ms = $ms; $o.Done = $true
                }
                while ($list.Count -and $list[0].Done) { $head = $list[0]; $list.RemoveAt(0); if (-not $head.Skip) { & $record $t $head.At $head.Ms } }
            }
            $loopAt = Get-Date
            $stallPass = $S.LockStall; $S.LockStall = $false   # mesures en attente pendant le blocage : ignorées au passage suivant aussi

            $now = Get-Date
            # Toutes les 10 s : résumé par cible (médiane, pertes), débits, écriture du CSV.
            if ($now -ge $bucketEnd) {
                foreach ($t in $S.Targets) {
                    [Threading.Monitor]::Enter($S.Lock)
                    try { $vals = @($t.Buf); $t.Buf.Clear() } finally { [Threading.Monitor]::Exit($S.Lock) }
                    if (-not $vals.Count) { continue }
                    $okv = @($vals | Where-Object { $_ -ge 0 } | Sort-Object)
                    [Threading.Monitor]::Enter($S.Lock)   # le rapport peut être lu pendant la surveillance
                    try { [void]$t.Buckets.Add(@{ T = $bucketEnd.AddSeconds(-10); Med = $(if ($okv.Count) { $okv[[math]::Floor(($okv.Count - 1) / 2)] } else { -1 }); Max = $(if ($okv.Count) { $okv[-1] } else { -1 }); Loss = 1 - $okv.Count / $vals.Count }) } finally { [Threading.Monitor]::Exit($S.Lock) }
                }
                $bucketEnd = $bucketEnd.AddSeconds(10)
                # Fichier ouvert dans Excel (verrouillé) : lignes gardées pour l'écriture suivante (au plus 2 Mo).
                if ($csvBuf.Length) { try { [IO.File]::AppendAllText($S.Csv, $csvBuf.ToString(), $enc); [void]$csvBuf.Clear() } catch { if ($csvBuf.Length -gt 2MB) { [void]$csvBuf.Clear() } } }
            }
            if ($now -ge $nextTraffic) {
                $nextTraffic = $now.AddSeconds(10)
                $tr = @{ T = $now; OwnDown = $null; OwnUp = $null; LineDown = $null; LineUp = $null }
                if ($nic) {
                    try {
                        $st = $nic.GetIPv4Statistics()
                        $cur = @{ T = $now; Rx = [double]$st.BytesReceived; Tx = [double]$st.BytesSent }
                        if ($lastNic) { $dt = [math]::Max(1, ($now - $lastNic.T).TotalSeconds); $tr.OwnDown = [math]::Round(($cur.Rx - $lastNic.Rx) * 8 / 1e6 / $dt, 2); $tr.OwnUp = [math]::Round(($cur.Tx - $lastNic.Tx) * 8 / 1e6 / $dt, 2) }
                        $lastNic = $cur
                    } catch { }
                }
                if ($S.Box.Upnp) {
                    try {
                        $rx = [double](& $soap $S.Box.Upnp 'GetTotalBytesReceived').NewTotalBytesReceived
                        $tx = [double](& $soap $S.Box.Upnp 'GetTotalBytesSent').NewTotalBytesSent
                        $cur = @{ T = $now; Rx = $rx; Tx = $tx }
                        if ($lastLine) {
                            $dt = [math]::Max(1, ($now - $lastLine.T).TotalSeconds)
                            $dr = $cur.Rx - $lastLine.Rx; if ($dr -lt 0) { $dr += 4294967296 }   # compteurs 32 bits : tour complet
                            $du = $cur.Tx - $lastLine.Tx; if ($du -lt 0) { $du += 4294967296 }
                            $tr.LineDown = [math]::Round($dr * 8 / 1e6 / $dt, 2); $tr.LineUp = [math]::Round($du * 8 / 1e6 / $dt, 2)
                        }
                        $lastLine = $cur
                    } catch { }
                }
                if ($null -ne $tr.OwnDown -or $null -ne $tr.LineDown) { [Threading.Monitor]::Enter($S.Lock); try { [void]$S.Traffic.Add($tr) } finally { [Threading.Monitor]::Exit($S.Lock) } }
            }
            # Wi-Fi toutes les 30 s : signal, borne (BSSID), canal ; changement de borne et décrochage signalés.
            if ($S.Wireless -and $now -ge $nextWifi) {
                $nextWifi = $now.AddSeconds(30)
                try {
                    $txt = @(Get-NetshLines 'wlan show interfaces')
                    $w = @{ T = $now; Signal = $null; Bssid = $null; Channel = $null; Rate = $null; Ssid = $null }
                    foreach ($l in $txt) {
                        if ($l -match '^\s*Signal\s*:\s*(\d+)\s*%') { $w.Signal = [int]$Matches[1] }
                        # « BSSID », « AP BSSID » (24H2) ou « Point d'accès… » (26H2) : seule autre adresse que celle de la carte.
                        elseif ($l -notmatch '^\s*(Adresse physique|Physical address)' -and $l -match ':\s*([0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5})\s*$') { $w.Bssid = $Matches[1].ToLower() }
                        elseif ($l -match '^\s*(Canal|Channel)\s*:\s*(\d+)') { $w.Channel = [int]$Matches[2] }
                        elseif ($l -match '^\s*SSID\s*:\s*(.+)$') { $w.Ssid = $Matches[1].Trim() }
                        elseif ($l -match '(réception|Receive rate)[^:]*:\s*([\d.,]+)') { $w.Rate = $Matches[2] }
                    }
                    [Threading.Monitor]::Enter($S.Lock); try { [void]$S.Wifi.Add($w) } finally { [Threading.Monitor]::Exit($S.Lock) }
                    if (-not $w.Bssid) { if (-not $wifiDown) { & $evt 'Wi-Fi : déconnecté'; $wifiDown = $true } }
                    else {
                        if ($wifiDown) { & $evt "Wi-Fi : reconnecté ($($w.Signal) %)"; $wifiDown = $false }
                        if ($lastBssid -and $w.Bssid -ne $lastBssid) { & $evt "Wi-Fi : changement de borne ($lastBssid → $($w.Bssid), signal $($w.Signal) %)" }
                        $lastBssid = $w.Bssid
                    }
                } catch { }
            }
            # Appareils du réseau local toutes les 5 min (table ARP) : nouveaux appareils signalés.
            if ($S.Options.Lan -and $now -ge $nextArp -and $S.LanDone) {
                $nextArp = $now.AddMinutes(5)
                try {
                    foreach ($nb in @(Get-NetNeighbor -InterfaceIndex $S.Main.Index -AddressFamily IPv4 -ErrorAction Stop | Where-Object { "$($_.State)" -in 'Reachable', 'Stale', 'Delay', 'Probe' -and $_.LinkLayerAddress -and $_.LinkLayerAddress -notmatch '^(00-){5}00$|^(FF-){5}FF$' })) {
                        $ip = "$($nb.IPAddress)"
                        if ($ip -match '^(22[4-9]|23\d|255)\.') { continue }
                        $d = $S.Devices[$ip]
                        if ($d) { $d.Last = $now }
                        else { [Threading.Monitor]::Enter($S.Lock); try { $S.Devices[$ip] = @{ Ip = $ip; Mac = "$($nb.LinkLayerAddress)"; Name = ''; Kind = 'Appareil apparu pendant la surveillance'; Ports = @(); First = $now; Last = $now } } finally { [Threading.Monitor]::Exit($S.Lock) }; & $evt "Réseau local : nouvel appareil $ip ($($nb.LinkLayerAddress))" }
                    }
                } catch { }
            }
            Start-Sleep -Milliseconds 20
        }
        # Arrêt : mesures encore en attente abandonnées (ni comptées ni écrites).
        foreach ($t in $S.Targets) { foreach ($o in $pend[$t.Key]) { try { if ($o.C) { $o.C.Dispose() } } catch { }; if ($o.Task -and $o.Task.IsFaulted) { $null = $o.Task.Exception } } }
        if ($csvBuf.Length) { try { [IO.File]::AppendAllText($S.Csv, $csvBuf.ToString(), $enc) } catch { } }
        $now = Get-Date
        [Threading.Monitor]::Enter($S.Lock)
        try { foreach ($t in $S.Targets) { if ($t.Run -ge 2) { [void]$t.Outages.Add(@{ From = $t.Down; Sec = [math]::Max(1, [int]($now - $t.Down).TotalSeconds) }) } } }
        finally { [Threading.Monitor]::Exit($S.Lock) }
    }
    catch { $S.Error = "$($_.Exception.Message) (ligne $($_.InvocationInfo.ScriptLineNumber))" }
    finally { $S.End = Get-Date; $S.Done = $true }
}

# Inventaire du réseau local (espace d'exécution séparé, au départ) : balayage du sous-réseau (ping), table ARP,
# nom (DNS inverse) et type probable d'après les ports ouverts et l'adresse matérielle.
$NetLanEngine = {
    $S = $Shared
    try {
        $m = $S.Main
        $ipN = { param($ip) $b = [Net.IPAddress]::Parse($ip).GetAddressBytes(); [Array]::Reverse($b); [uint64][BitConverter]::ToUInt32($b, 0) }
        $ipS = { param([uint64]$n) '{0}.{1}.{2}.{3}' -f (($n -shr 24) -band 255), (($n -shr 16) -band 255), (($n -shr 8) -band 255), ($n -band 255) }
        $prefix = [math]::Max($m.Prefix, 22)   # 1 022 adresses au plus
        $mask = ([uint64]4294967295 -shl (32 - $prefix)) -band [uint64]4294967295
        $net = (& $ipN $m.Ip) -band $mask
        $count = [math]::Pow(2, 32 - $prefix) - 2
        $all = @(for ($i = 1; $i -le $count; $i++) { & $ipS ($net + $i) })
        $S.LanState = "balayage de $($all.Count) adresses…"
        for ($i = 0; $i -lt $all.Count; $i += 128) {
            if ($S.Stop) { return }
            $tasks = @($all[$i..([math]::Min($i + 127, $all.Count - 1))] | ForEach-Object { (New-Object Net.NetworkInformation.Ping).SendPingAsync($_, 700) })
            try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks, 1500) } catch { }
        }
        $now = Get-Date
        $found = @(Get-NetNeighbor -InterfaceIndex $m.Index -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { "$($_.State)" -in 'Reachable', 'Stale', 'Delay', 'Probe', 'Permanent' -and $_.LinkLayerAddress -and $_.LinkLayerAddress -notmatch '^(00-){5}00$|^(FF-){5}FF$' -and "$($_.IPAddress)" -notmatch '^(22[4-9]|23\d|255)\.' })
        $list = @(foreach ($nb in $found) { @{ Ip = "$($nb.IPAddress)"; Mac = "$($nb.LinkLayerAddress)"; Name = ''; Kind = ''; Ports = @(); First = $now; Last = $now } })
        $list += @{ Ip = $m.Ip; Mac = ''; Name = $env:COMPUTERNAME; Kind = 'Ce poste'; Ports = @(); First = $now; Last = $now }
        $S.LanState = "$($list.Count) appareil(s) : noms et types…"
        # Noms (DNS inverse) en parallèle.
        $names = @(foreach ($d in $list) { @{ D = $d; Task = [Net.Dns]::GetHostEntryAsync($d.Ip) } })
        try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($names | ForEach-Object Task), 3000) } catch { }
        foreach ($x in $names) { if ("$($x.Task.Status)" -eq 'RanToCompletion' -and -not $x.D.Name) { $h = "$($x.Task.Result.HostName)"; if ($h -and $h -ne $x.D.Ip) { $x.D.Name = $h.Split('.')[0] } } elseif ($x.Task.IsFaulted) { $null = $x.Task.Exception } }
        # Ports ouverts (connexion de 800 ms au plus), par paquets.
        foreach ($d in $list) {
            if ($S.Stop) { return }
            if ($d.Kind -eq 'Ce poste') { continue }
            $probes = @(foreach ($p in $S.Ports) { $c = New-Object Net.Sockets.TcpClient; @{ P = $p; C = $c; Task = $(try { $c.ConnectAsync($d.Ip, $p) } catch { $null }) } })
            try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($probes | Where-Object Task | ForEach-Object Task), 800) } catch { }
            $d.Ports = @($probes | Where-Object { $_.Task -and "$($_.Task.Status)" -eq 'RanToCompletion' -and $_.C.Connected } | ForEach-Object P)
            foreach ($x in $probes) { if ($x.Task -and $x.Task.IsFaulted) { $null = $x.Task.Exception }; try { $x.C.Dispose() } catch { } }
            $p = $d.Ports
            # Adresse matérielle « privée » (2e caractère 2, 6, A ou E) : téléphones et PC récents en Wi-Fi.
            $private = $d.Mac -match '^.[26AEae]'
            $d.Kind = if ($d.Ip -eq $m.Gateway) { 'Box ou routeur' }
                      elseif ($p -contains 9100 -or $p -contains 631) { 'Imprimante' }
                      elseif ($p -contains 8009) { 'TV, Chromecast ou enceinte connectée' }
                      elseif ($p -contains 62078) { 'iPhone ou iPad' }
                      elseif ($p -contains 554) { 'Caméra IP ou enregistreur' }
                      elseif ($p -contains 5000 -and $p -contains 445) { 'NAS (Synology probable)' }
                      elseif ($p -contains 3389) { 'PC ou serveur Windows (Bureau à distance ouvert)' }
                      elseif ($p -contains 445) { 'PC Windows, NAS ou Mac (partage de fichiers)' }
                      elseif ($private) { 'Téléphone, tablette ou PC portable en Wi-Fi (adresse privée)' }
                      elseif ($p -contains 80 -or $p -contains 443) { 'Appareil avec interface web (borne, switch, caméra…)' }
                      else { 'Appareil (type inconnu)' }
        }
        [Threading.Monitor]::Enter($S.Lock); try { foreach ($d in $list) { if (-not $S.Devices.ContainsKey($d.Ip)) { $S.Devices[$d.Ip] = $d } } } finally { [Threading.Monitor]::Exit($S.Lock) }
        $S.LanState = "$($list.Count) appareil(s) trouvé(s), suivi toutes les 5 min"
        [void]$S.Events.Add(@{ T = Get-Date; Text = "Réseau local : $($list.Count) appareil(s) trouvé(s)" })
    }
    catch { $S.LanState = "inventaire interrompu : $($_.Exception.Message)" }
    finally { $S.LanDone = $true }
}

