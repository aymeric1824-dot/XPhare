#region Corrections : aperçu, scénarios, photo du système avant / après, corrections sur un autre poste

# --- Aperçu d'une correction : ce qu'elle fait, ce qui est sauvegardé avant, comment l'annuler, les commandes lancées.
function Get-FixPreviewText([string]$Id) {
    $f = $DiagFixes[$Id]
    if (-not $f) { return "Correction inconnue : $Id" }
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("$($f.Label)")
    if ($f.Help) { [void]$lines.Add("$($f.Help)") }
    [void]$lines.Add('')
    [void]$lines.Add($(if ($f.Admin) { 'Lancée en administrateur (une demande de droits si l''outil ne l''est pas).' } else { 'Lancée dans le compte de l''utilisateur, sans droits administrateur.' }))
    if ($f.Confirm) { [void]$lines.Add("Avertissement : $(("$($f.Confirm)" -replace '\s*\r?\n\s*', ' ').Trim())") }
    $prot = Get-FixProtection $Id
    if ($prot) {
        $saved = @(@($prot.Registry | ForEach-Object { "registre $(($_ -split '\|')[0])\$(($_ -split '\|')[1])" }) + @($prot.Files | ForEach-Object { "fichier $_" }) + @(if ($prot.Restore) { 'point de restauration du système' }))
        [void]$lines.Add("Sauvegardé avant : $($saved -join ' ; ').")
        [void]$lines.Add('Annulable ensuite : bouton « Annuler » du diagnostic.')
    }
    else { [void]$lines.Add('Rien n''est sauvegardé avant : pas d''annulation automatique.') }
    if ("$($f.Help) $($f.Confirm)" -match '(?i)red[ée]marr') { [void]$lines.Add('Redémarrage du poste nécessaire ou provoqué.') }
    if (Test-SchedulableFix $Id) { [void]$lines.Add('Possible aussi au prochain démarrage ou sur un autre poste du réseau.') }
    [void]$lines.Add('')
    if ($f.Admin) { [void]$lines.Add('Commandes :'); foreach ($c in @("$($f.Admin)" -split '\s*;\s*|\r?\n' | Where-Object { $_.Trim() } | Select-Object -First 12)) { [void]$lines.Add("  $($c.Trim())") } }
    elseif ($f.User) { [void]$lines.Add('Action interne de l''outil (ouverture d''une page, d''un panneau ou relance d''un programme).') }
    ($lines -join "`n").Trim()
}

function Show-FixPreview([string]$Id, [string]$Theme) {
    if (-not $DiagFixes.Contains($Id)) { return }
    $ans = Show-XMessage "$(Get-FixPreviewText $Id)`n`nAppliquer cette correction maintenant ?" "XPhare · Aperçu : $($DiagFixes[$Id].Label)" 'YesNo' 'Question'
    if ($ans -eq 'Yes') { $script:ExplainShownFor = $Id; Invoke-DiagFix $Id $Theme }
}

# Clic droit sur un bouton de correction : aperçu détaillé. Tag du bouton : @{ Fix; Theme }.
function Add-FixPreviewMenu($Button) {
    $Button.ToolTip = "$($Button.ToolTip)`n(Clic droit : aperçu détaillé avant d'appliquer)".Trim()
    $Button.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; $t = $s.Tag; Show-FixPreview $(if ($t.Fix) { $t.Fix } else { $t.Key }) $(if ($t.Theme) { $t.Theme } else { '' }) })
}

# --- Scénarios : plusieurs corrections dans l'ordre, arrêt au premier échec ou refus ; thème analysé une fois à la fin.
$DiagScenarios = [ordered]@{
    NetworkFull = @{ Label = 'Réseau : remise à zéro complète'; Theme = 'Network'; Glyph = 'E968'
                     Steps = 'TimeSync', 'DnsRenew', 'ProxySync', 'HostsReset', 'NetStack'; Help = 'Heure, IP et DNS, proxy de Windows, fichier hosts, puis Winsock et TCP/IP (redémarrage ensuite)' }
    UpdatesDeep = @{ Label = 'Windows Update en profondeur'; Theme = 'Updates'; Glyph = 'E72C'
                     Steps = 'TimeSync', 'DiskClean', 'WuReset', 'SystemRepair'; Help = 'Heure, place libre, réinitialisation de Windows Update, puis réparation de l''image Windows (DISM et SFC)' }
    PrintStuck  = @{ Label = 'Impression bloquée'; Theme = 'Print'; Glyph = 'E749'
                     Steps = 'SpoolerStart', 'Spooler', 'PrintDefault'; Help = 'Service d''impression démarré, file vidée, imprimante par défaut fixée' }
    Office365   = @{ Label = 'Microsoft 365 et Teams'; Theme = 'Office'; Glyph = 'E715'
                     Steps = 'TimeSync', 'StrongCrypto', 'TeamsCache', 'OneDriveStart', 'OfficeRepair'; Help = 'Heure, TLS 1.2, cache de Teams, OneDrive relancé, puis réparation d''Office' }
    SoundCam    = @{ Label = 'Son, caméra et micro'; Theme = 'Office'; Glyph = 'E720'
                     Steps = 'Audiosrv', 'CamAllow', 'MicAllow'; Help = 'Service audio relancé, caméra et micro autorisés pour les applications' }
}

# Étapes connues de l'outil seulement (une correction retirée d'une version ne casse pas le scénario).
function Get-ScenarioSteps($Scenario, $Fixes) { @($Scenario.Steps | Where-Object { $Fixes.Contains($_) }) }

# Déroulé : 'ok' tant que tout passe ; arrêt au premier échec ou refus. $Run : scriptblock qui lance une étape et renvoie son issue.
function Invoke-ScenarioSteps([string[]]$Steps, [scriptblock]$Run) {
    $done = New-Object System.Collections.ArrayList
    foreach ($s in $Steps) {
        $outcome = & $Run $s
        [void]$done.Add(@{ Step = $s; Outcome = $outcome })
        if ($outcome -ne 'ok') { return @{ Done = $done; Stopped = $s; Outcome = $outcome } }
    }
    @{ Done = $done; Stopped = $null; Outcome = 'ok' }
}

function Invoke-DiagScenario([string]$Key) {
    $sc = $DiagScenarios[$Key]
    if (-not $sc -or (Test-AuditBlocked "le scénario « $($sc.Label) »") -or (Test-RunBusy) -or $script:DiagBusy) { return }
    $steps = Get-ScenarioSteps $sc $DiagFixes
    $choices = @($steps | ForEach-Object { @{ Key = $_; Label = $DiagFixes[$_].Label; Detail = "$($DiagFixes[$_].Help)"; Checked = $true; Enabled = $true } })
    $r = Show-ChoiceDialog $sc.Label "Corrections lancées l'une après l'autre, dans cet ordre. Arrêt au premier échec ; chaque correction garde ses questions et sa sauvegarde." @(@{ Header = 'Étapes'; Choices = $choices })
    if ($null -eq $r) { return }
    $todo = @($steps | Where-Object { $r[$_] })
    if (-not $todo.Count) { return }
    Write-Log "Diagnostic · scénario « $($sc.Label) » : $(($todo | ForEach-Object { $DiagFixes[$_].Label }) -join ' → ')"
    Invoke-QueuedAction "Scénario : $($sc.Label)" {
        param($d)
        $res = Invoke-ScenarioSteps $d.Todo { param($s) Invoke-DiagFixTracked $s ''; $script:LastFixOutcome }
        if ($d.Sc.Theme -and $DiagThemes.Contains($d.Sc.Theme)) { Invoke-DiagTheme $d.Sc.Theme }
        if ($res.Stopped) { throw "arrêté à « $($DiagFixes[$res.Stopped].Label) » ($($res.Outcome))" }
        "$($d.Todo.Count) correction(s) faite(s)"
    } @{ Todo = $todo; Sc = $sc } '*'
}

function Select-DiagScenario {
    $choices = @($DiagScenarios.Keys | ForEach-Object { @{ Key = $_; Label = $DiagScenarios[$_].Label; Detail = $DiagScenarios[$_].Help; Checked = $false; Enabled = $true } })
    $r = Show-ChoiceDialog 'Scénarios de réparation' 'Choisir un scénario : ses étapes sont proposées ensuite, à décocher au besoin.' @(@{ Header = 'Scénarios'; Single = $true; Choices = $choices })
    if ($null -eq $r) { return }
    $k = @($DiagScenarios.Keys | Where-Object { $r[$_] })[0]
    if ($k) { Invoke-DiagScenario $k }
}

# --- Photo du système : services, programmes au démarrage, pilotes, logiciels, tâches planifiées, réglages réseau.
# Prise avant de corriger (ou à la visite précédente), comparée ensuite : ce qui a changé sur le poste.
$SnapshotDir = Join-Path $LogDir 'Photos'
$script:SnapshotDiff = $null

function Get-SystemSnapshot {
    $runKeys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $startup = @{}
    foreach ($k in $runKeys) { $p = Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue; if ($p) { foreach ($n in $p.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }) { $startup["$($n.Name)"] = "$($n.Value)" } } }
    foreach ($d in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) { foreach ($f in @(Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue)) { $startup[$f.Name] = $f.FullName } }
    $services = @{}; foreach ($s in @(Get-CimInstance Win32_Service -Property Name, StartMode, State -ErrorAction SilentlyContinue)) { $services[$s.Name] = "$($s.StartMode) / $($s.State)" }
    $drivers = @{}; foreach ($s in @(Get-CimInstance Win32_SystemDriver -Property Name, StartMode, State -ErrorAction SilentlyContinue)) { $drivers[$s.Name] = "$($s.StartMode) / $($s.State)" }
    $apps = @{}
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($a in @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName)) { $apps["$($a.DisplayName)".Trim()] = "$($a.DisplayVersion)" }
    $tasks = @{}; foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })) { $tasks["$($t.TaskPath)$($t.TaskName)"] = "$($t.State)" }
    $settings = @{}
    $inet = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    $settings['Proxy du compte'] = "$(if ($inet.ProxyEnable) { $inet.ProxyServer } else { 'aucun' })$(if ($inet.AutoConfigURL) { " · script $($inet.AutoConfigURL)" })"
    $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    $settings['Fichier hosts'] = try { (Get-FileHash -LiteralPath $hosts -Algorithm SHA256 -ErrorAction Stop).Hash.Substring(0, 12) } catch { 'illisible' }
    foreach ($n in @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object ServerAddresses)) { $settings["DNS $($n.InterfaceAlias)"] = ($n.ServerAddresses -join ', ') }
    @{ Date = (Get-Date).ToString('s'); Pc = $env:COMPUTERNAME; Services = $services; Startup = $startup; Drivers = $drivers; Apps = $apps; Tasks = $tasks; Settings = $settings }
}

# Différences entre deux photos (tables nom → valeur par catégorie) : ajouté, retiré, modifié.
$SnapshotCategories = [ordered]@{ Apps = 'Logiciels'; Startup = 'Démarrage'; Services = 'Services'; Drivers = 'Pilotes'; Tasks = 'Tâches planifiées'; Settings = 'Réglages réseau' }
function ConvertTo-SnapshotTable($Value) {
    $t = @{}
    if ($Value -is [hashtable]) { foreach ($k in $Value.Keys) { $t["$k"] = "$($Value[$k])" } }
    elseif ($Value) { foreach ($p in $Value.PSObject.Properties) { $t["$($p.Name)"] = "$($p.Value)" } }
    $t
}
function Compare-SystemSnapshot($Old, $New) {
    foreach ($cat in $SnapshotCategories.Keys) {
        $a = ConvertTo-SnapshotTable $Old.$cat; $b = ConvertTo-SnapshotTable $New.$cat
        foreach ($k in @($b.Keys | Sort-Object)) {
            if (-not $a.ContainsKey($k)) { [pscustomobject]@{ Category = $SnapshotCategories[$cat]; Name = $k; Change = 'ajouté'; Before = ''; After = $b[$k] } }
            elseif ($a[$k] -ne $b[$k]) { [pscustomobject]@{ Category = $SnapshotCategories[$cat]; Name = $k; Change = 'modifié'; Before = $a[$k]; After = $b[$k] } }
        }
        foreach ($k in @($a.Keys | Where-Object { -not $b.ContainsKey($_) } | Sort-Object)) { [pscustomobject]@{ Category = $SnapshotCategories[$cat]; Name = $k; Change = 'retiré'; Before = $a[$k]; After = '' } }
    }
}

function Get-LatestSnapshotFile {
    @(Get-ChildItem -LiteralPath $SnapshotDir -Filter "Photo_$($env:COMPUTERNAME)_*.json" -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending)[0]
}

function Read-SnapshotFile([string]$Path) {
    try { Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { Write-Log "Photo du système illisible ($Path) : $($_.Exception.Message)" 'WARN'; $null }
}

function Get-SnapshotNow {
    @(Invoke-InBackground -Functions 'Get-SystemSnapshot' -Variables @{} -Script { Get-SystemSnapshot })[0]
}

# Nouvelle photo, enregistrée (dossier des journaux, 10 dernières gardées).
function Save-SystemSnapshot {
    if ($script:DiagBusy) { return }
    $script:DiagBusy = 'Snapshot'; $StatusText.Text = 'Photo du système…'
    try { $snap = Get-SnapshotNow } finally { $script:DiagBusy = $null; $StatusText.Text = '' }
    if (-not $snap) { Show-Toast 'Photo du système impossible' 'err'; return }
    try {
        New-Item -ItemType Directory -Path $SnapshotDir -Force -ErrorAction Stop | Out-Null
        $file = Join-Path $SnapshotDir ('Photo_{0}_{1:yyyyMMdd_HHmmss}.json' -f $env:COMPUTERNAME, (Get-Date))
        [IO.File]::WriteAllText($file, ($snap | ConvertTo-Json -Depth 4 -Compress), (New-Object Text.UTF8Encoding $false))
        Get-ChildItem -LiteralPath $SnapshotDir -Filter "Photo_$($env:COMPUTERNAME)_*.json" -File | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Force -ErrorAction SilentlyContinue
        Write-Log ("Photo du système enregistrée : {0} services, {1} au démarrage, {2} logiciels · {3}" -f @($snap.Services.Keys).Count, @($snap.Startup.Keys).Count, @($snap.Apps.Keys).Count, $file)
        Show-Toast 'Photo du système prise : la comparer après les corrections'
        if ($script:View -eq 'Diag') { Update-DiagBar }
        $file
    }
    catch { Write-Log "Photo du système non enregistrée : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Photo non enregistrée (voir le journal)' 'err' }
}

# Compare l'état actuel à la dernière photo : résultat dans le journal, repris dans le rapport pour le client.
function Compare-WithSnapshot {
    $last = Get-LatestSnapshotFile
    if (-not $last) { Show-Toast 'Aucune photo du système : en prendre une avant de corriger' 'info'; return }
    $old = Read-SnapshotFile $last.FullName
    if (-not $old) { return }
    $when = [datetime]::MinValue
    if (-not [datetime]::TryParse("$($old.Date)", [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind', [ref]$when)) { Show-Toast 'Photo du système abîmée : en prendre une nouvelle' 'err'; Write-Log "Photo du système illisible (date) : $($last.FullName)" 'WARN'; return }
    if ($script:DiagBusy) { return }
    $script:DiagBusy = 'Snapshot'; $StatusText.Text = 'Comparaison avec la photo du système…'
    try { $now = Get-SnapshotNow } finally { $script:DiagBusy = $null; $StatusText.Text = '' }
    if (-not $now) { Show-Toast 'Comparaison impossible' 'err'; return }
    $changes = @(Compare-SystemSnapshot $old $now)
    $script:SnapshotDiff = @{ Since = $when; Changes = $changes }
    Write-Log ("Photo du système du {0:dd/MM/yyyy à HH:mm} comparée : {1} changement(s)." -f $when, $changes.Count)
    foreach ($c in $changes | Select-Object -First 60) { Write-Log "  $($c.Category) · $($c.Name) : $($c.Change)$(if ($c.Before -or $c.After) { " ($($c.Before) → $($c.After))" })" }
    $sum = ($changes | Group-Object Category | ForEach-Object { "$($_.Name) : $($_.Count)" }) -join "`n"
    [void](Show-XMessage ("Depuis la photo du {0:dd/MM/yyyy à HH:mm} : {1} changement(s).`n`n{2}`n`nDétail dans le journal et dans le rapport pour le client." -f $when, $changes.Count, $(if ($sum) { $sum } else { 'Rien n''a changé.' })) 'XPhare · Photo du système' 'OK' 'Information')
}

# --- Corrections sur un autre poste (après « Analyser un autre poste ») : mêmes corrections que « au prochain
# démarrage » (administrateur, sans l'utilisateur), lancées par WinRM avec le compte du technicien, sauvegarde comprise.
function New-RemoteFixScript($Items) {
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("`$ErrorActionPreference = 'Stop'; `$ProgressPreference = 'SilentlyContinue'")
    foreach ($x in $Items) {
        $f = $DiagFixes[$x.Fix]
        $prot = Get-FixProtection $x.Fix
        if ($prot) { [void]$lines.Add("try {`r`n$(New-ProtectionScript $x.Fix $f.Label $x.Theme $prot (Join-Path $AdminDir 'Protection_distance.txt'))`r`n} catch { }") }
        [void]$lines.Add("try {`r`n$(ConvertTo-InlineFix $f.Admin)`r`n[pscustomobject]@{ Label = $(ConvertTo-PsLiteral $f.Label); Ok = `$true; Text = 'Fait' } }`r`ncatch { [pscustomobject]@{ Label = $(ConvertTo-PsLiteral $f.Label); Ok = `$false; Text = `$_.Exception.Message } }")
    }
    $lines -join "`r`n"
}

function Invoke-RemoteFixes([string]$Pc, $Items) {
    if ((Test-AuditBlocked 'les corrections sur un autre poste') -or -not $Items) { return }
    $list = @($Items | Sort-Object Fix -Unique)
    $choices = @($list | ForEach-Object { @{ Key = $_.Fix; Label = $DiagFixes[$_.Fix].Label; Detail = "$($_.Label) · $($DiagFixes[$_.Fix].Help)"; Checked = $false; Enabled = $true } })
    $r = Show-ChoiceDialog "Corriger $Pc à distance" "Corrections lancées sur $Pc avec votre compte, sans intervention de l'utilisateur (sauvegarde des réglages sur ce poste-là). Rien n'est coché : choisir ce qui doit l'être." @(@{ Header = 'Corrections'; Choices = $choices })
    if ($null -eq $r) { return }
    $todo = @($list | Where-Object { $r[$_.Fix] })
    if (-not $todo.Count) { return }
    if ((Show-XMessage "Lancer $($todo.Count) correction(s) sur $Pc maintenant ?`n`n$(($todo | ForEach-Object { '· ' + $DiagFixes[$_.Fix].Label }) -join "`n")" 'XPhare · Corriger à distance' 'YesNo' 'Warning') -ne 'Yes') { return }
    Write-Log "Corrections à distance sur $Pc : $(($todo | ForEach-Object { $DiagFixes[$_.Fix].Label }) -join ', ')"
    $script:DiagBusy = 'Remote'; $StatusText.Text = "Corrections sur $Pc…"
    try {
        $out = @(Invoke-InBackground -Functions @() -Variables @{ Pc = $Pc; Code = (New-RemoteFixScript $todo) } -Script {
            try { @(Invoke-Command -ComputerName $Pc -ScriptBlock ([scriptblock]::Create($Code)) -ErrorAction Stop) } catch { [pscustomobject]@{ Label = 'Connexion'; Ok = $false; Text = $_.Exception.Message } }
        })
    }
    finally { $script:DiagBusy = $null; $StatusText.Text = '' }
    # Seuls les résultats { Label; Ok; Text } comptent : le texte écrit par les commandes des corrections est ignoré.
    $out = @($out | Where-Object { $_ -and $_.PSObject.Properties['Ok'] })
    foreach ($o in $out) {
        Write-Log "  $Pc · $($o.Label) : $(if ($o.Ok) { 'OK' } else { "ERREUR - $($o.Text)" })" $(if ($o.Ok) { 'INFO' } else { 'ERROR' })
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Sur $Pc : $($o.Label)" }) "$($o.Text)" (-not $o.Ok)
    }
    $bad = @($out | Where-Object { -not $_.Ok }).Count
    Show-Toast $(if ($bad) { "$bad correction(s) en échec sur $Pc (voir le journal)" } else { "$($out.Count) correction(s) faite(s) sur $Pc" }) $(if ($bad) { 'err' } else { 'ok' })
}
#endregion
