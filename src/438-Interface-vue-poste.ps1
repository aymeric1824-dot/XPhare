#region Interface : vue Poste (vue d'ensemble d'un PC client)
# Pendant de la vue Serveur pour les postes clients : cartes d'état, outils Windows, accès au contrôle et au diagnostic.

# Antivirus d'après le Centre de sécurité (productState : 2e octet = activé (1x), 3e octet = signatures, 00 = à jour).
function ConvertTo-AntivirusCard($Products) {
    $all = @($Products | Where-Object { $_ })
    $on = @($all | Where-Object { (([int]$_.productState -shr 12) -band 0xF) -eq 1 })
    if (-not $on.Count) {
        if ($all.Count) { return @{ Value = 'Désactivé'; Detail = (@($all | ForEach-Object displayName | Sort-Object -Unique) -join ', '); State = 'err' } }
        return @{ Value = 'Aucun'; Detail = 'aucun antivirus détecté par Windows'; State = 'err' }
    }
    $names = @($on | ForEach-Object displayName | Sort-Object -Unique) -join ', '
    if ($on | Where-Object { (([int]$_.productState -shr 4) -band 0xF) -ne 0 }) { return @{ Value = 'Pas à jour'; Detail = "$names : signatures pas à jour"; State = 'warn' } }
    @{ Value = 'Actif'; Detail = "$names : actif et à jour"; State = 'ok' }
}

# État de la batterie (pourcentage de la capacité d'origine, la plus usée si plusieurs) d'après le rapport powercfg.
function Get-BatteryWear {
    $xml = Join-Path ([IO.Path]::GetTempPath()) "XPhare_batterie_vue_$PID.xml"
    try {
        powercfg.exe /batteryreport /xml /output $xml | Out-Null
        $report = [xml][IO.File]::ReadAllText($xml)
    }
    catch { return $null }
    finally { try { [IO.File]::Delete($xml) } catch { } }
    $pcts = @($report.BatteryReport.Batteries.Battery | Where-Object { [double]$_.DesignCapacity -gt 0 } |
              ForEach-Object { [math]::Min(100, 100 * [double]$_.FullChargeCapacity / [double]$_.DesignCapacity) })
    if ($pcts.Count) { ($pcts | Measure-Object -Minimum).Minimum }
}

function Get-PosteOverview {
    $av = ConvertTo-AntivirusCard @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue)
    # Antivirus rangé après Windows et la dernière mise à jour (les deux premières cartes communes, toujours présentes).
    $sys = @(Get-OverviewSystemCards)
    $sys[0..1]
    New-OverviewCard 'SÉCURITÉ' 'ANTIVIRUS' $av.Value $av.Detail $av.State
    $sys[2..($sys.Count - 1)]
    $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bat) {
        $wear = Get-BatteryWear
        $charge = "charge actuelle $($bat.EstimatedChargeRemaining) %"
        if ($null -ne $wear) { New-OverviewCard 'MATÉRIEL' 'BATTERIE' ('{0:N0} %' -f $wear) "de la capacité d'origine · $charge" $(if ($wear -lt 50) { 'err' } elseif ($wear -lt 70) { 'warn' } else { 'ok' }) }
        else { New-OverviewCard 'MATÉRIEL' 'BATTERIE' "$($bat.EstimatedChargeRemaining) %" 'charge actuelle (usure illisible)' 'info' }
    }
}

# Outils Windows utiles sur un poste : consoles présentes dans System32, et pages des Paramètres (adresses ms-settings:).
function Get-PosteConsoles {
    $sys = Join-Path $env:windir 'System32'
    $files = @(@('Gestion de l''ordinateur', 'compmgmt.msc'), @('Gestionnaire de périphériques', 'devmgmt.msc'), @('Gestion des disques', 'diskmgmt.msc'),
               @('Services', 'services.msc'), @('Observateur d''événements', 'eventvwr.msc'), @('Planificateur de tâches', 'taskschd.msc'),
               @('Programmes et fonctionnalités', 'appwiz.cpl'), @('Connexions réseau', 'ncpa.cpl'), @('Gestionnaire des tâches', 'Taskmgr.exe'))
    $out = @(foreach ($c in $files) { $p = Join-Path $sys $c[1]; if (Test-Path -LiteralPath $p) { [pscustomobject]@{ Label = $c[0]; Path = $p } } })
    $out + @([pscustomobject]@{ Label = 'Windows Update'; Path = 'ms-settings:windowsupdate' }, [pscustomobject]@{ Label = 'Sécurité Windows'; Path = 'windowsdefender:' })
}

function Show-Poste {
    $script:View = 'Poste'
    $FolderTools.Visibility = 'Collapsed'
    $Breadcrumb.Text = 'POSTE'
    $TitleMain.Text = 'Poste, '
    $TitleSub.Text = 'vue d''ensemble.'
    $Subtitle.Text = "$env:COMPUTERNAME · état du poste, outils Windows, contrôle et diagnostic."
    $ContentPanel.Children.Clear()
    Start-TitleTransition
    Add-AnimatedContent (New-SectionHeader '01' 'Vue d''ensemble' 'E9D2')
    $cards = New-Object Windows.Controls.StackPanel
    [void]$cards.Children.Add((New-ServerText 'Lecture de l''état du poste…' '#8A8A94'))
    Add-AnimatedContent $cards
    Add-AnimatedContent (New-SectionHeader '02' 'Outils Windows' 'E8A7')
    $wrap = New-Object Windows.Controls.WrapPanel
    foreach ($c in Get-PosteConsoles) {
        $path = $c.Path; $label = $c.Label
        [void]$wrap.Children.Add((New-ServerButton $label { try { Start-Process -FilePath $path -ErrorAction Stop } catch { Write-Log "$label : ouverture impossible : $($_.Exception.Message)" 'WARN'; Show-Toast "$label : ouverture impossible" 'err' } }.GetNewClosure() $path))
    }
    Add-AnimatedContent $wrap
    Add-AnimatedContent (New-SectionHeader '03' 'Analyses du poste' 'E9D9')
    $an = New-Object Windows.Controls.StackPanel
    [void]$an.Children.Add((New-ServerText "$CheckLabel : score de santé et points à corriger. Diagnostic : analyses détaillées par thème (réseau, impression, Office, disque, services…), avec une correction pour chaque point."))
    $btns = New-Object Windows.Controls.WrapPanel
    [void]$btns.Children.Add((New-ServerButton "Ouvrir le $($CheckLabel.ToLower())" { if ($script:CheckNode) { Select-Node $script:CheckNode } }))
    [void]$btns.Children.Add((New-ServerButton 'Ouvrir le diagnostic' { if ($script:DiagNode) { Select-Node $script:DiagNode } }))
    [void]$btns.Children.Add((New-ServerButton 'Coupures Bureau à distance' { Start-RdsAnalysis } 'Connexions Bureau à distance de ce poste sur 14 jours, chaque coupure croisée avec la veille, le Wi-Fi et la perte du réseau ou du VPN · rapport HTML · lecture seule'))
    [void]$an.Children.Add($btns)
    Add-AnimatedContent $an
    $ContentScroll.ScrollToTop()
    # Calculée à côté, comme la vue Serveur : une autre vue choisie entre-temps rend ce calcul obsolète.
    $token = [guid]::NewGuid()
    $script:PosteToken = $token
    $script:PosteOverviewDone = $false
    Start-InBackground -Functions @($OverviewFunctions + 'Get-PosteOverview', 'ConvertTo-AntivirusCard', 'Get-BatteryWear') `
        -Variables @{ IsAdmin = $IsAdmin; WindowsSupportEnd = $WindowsSupportEnd } `
        -Script { Get-PosteOverview } -State @{ Token = $token; Box = $cards } -OnDone {
            param($Result, $State)
            if ($script:PosteToken -ne $State.Token -or $script:View -ne 'Poste') { return }
            Add-OverviewCards $State.Box $Result 'État du poste illisible (voir le journal)'
            $script:PosteOverviewDone = $true
        }
}
#endregion
