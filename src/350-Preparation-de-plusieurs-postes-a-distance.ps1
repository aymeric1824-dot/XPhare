#region Préparation de plusieurs postes à distance
# Le panier lancé sur d'autres postes du réseau, sans y aller : fichiers copiés par le partage administratif C$ dans un
# dossier réservé aux administrateurs, puis exécution en compte Système par une tâche planifiée (schtasks à distance,
# pas besoin de WinRM). Seul ce qui tourne sans personne devant le poste est envoyé : installateurs MSI (silencieux),
# scripts, pilotes, logiciels Internet (winget) et mises à jour Windows. Installateurs .exe interactifs, Microsoft 365,
# réglages de session et autres réglages Windows : écartés, raison affichée (à faire avec l'outil sur le poste).
# Aucun redémarrage n'est lancé ; il est signalé. Suivi dans une fenêtre non bloquante (lecture de l'état sur chaque poste).
$DeployJobCode = @'
# XPhare : panier lancé à distance (compte Système). Écrit par XPhare, supprimé à la fin avec la tâche.
$ErrorActionPreference = 'Continue'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
# ConvertFrom-Json (PowerShell 5.1) rend une liste JSON en un seul objet : ForEach-Object la déroule.
# Fichiers illisibles (tronqués, bloqués par l'antivirus) : fin signalée et tâche retirée, sinon le suivi attendrait sans fin.
try {
    $steps = @(Get-Content -LiteralPath (Join-Path $dir 'steps.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json | ForEach-Object { $_ })
    $task = (Get-Content -LiteralPath (Join-Path $dir 'task.txt') -Raw -ErrorAction Stop).Trim()
}
catch {
    [IO.File]::WriteAllText((Join-Path $dir 'done.txt'), 'erreur', (New-Object Text.UTF8Encoding $false))
    & schtasks.exe /Delete /TN "XPhare_Deploy_$(Split-Path -Leaf $dir)" /F | Out-Null
    exit 1
}
$total = $steps.Count; $enc = New-Object Text.UTF8Encoding $false
$res = Join-Path $dir 'results.txt'; $stat = Join-Path $dir 'status.txt'
$script:reboot = $false
function Out-Status($n, $state, $name) { [IO.File]::WriteAllText($stat, "$n|$total|$state|$name", $enc) }
# Au-delà de 2 heures, une étape est arrêtée (installateur qui attend une réponse que personne ne voit) : erreur, étape suivante.
function Wait-Step($p) {
    $null = $p.Handle
    if (-not $p.WaitForExit(2 * 3600 * 1000)) { & taskkill.exe /PID $p.Id /T /F | Out-Null; throw 'arrêtée au bout de 2 heures sans fin (attend sans doute une réponse : à faire sur le poste)' }
    $p.ExitCode
}
function Add-Result($n, $state, $name, $msg) { [IO.File]::AppendAllText($res, ("{0}|{1}|{2}|{3}`r`n" -f $n, $state, ("$name" -replace '[\r\n|]+', ' '), ("$msg" -replace '[\r\n|]+', ' ')), $enc) }
$n = 0
foreach ($s in $steps) {
    $n++; Out-Status $n 'cours' $s.Name
    try {
        $f = if ($s.File) { Join-Path $dir $s.File }
        $msg = switch ($s.Kind) {
            'msi' {
                $c = Wait-Step (Start-Process msiexec.exe -ArgumentList "/i `"$f`" /qn /norestart /l*v `"$(Join-Path $dir "msi_$n.log")`"" -PassThru)
                if ($c -in 3010, 1641) { $script:reboot = $true; 'Installé (redémarrage requis)' } elseif ($c) { throw "code $c (journal msi_$n.log sur le poste)" } else { 'Installé' }
            }
            'ps1' { $c = Wait-Step (Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$f`"" -WorkingDirectory $dir -WindowStyle Hidden -PassThru); if ($c) { throw "code $c" } else { 'Terminé' } }
            'cmd' { $c = Wait-Step (Start-Process cmd.exe -ArgumentList "/c `"`"$f`"`"" -WorkingDirectory $dir -WindowStyle Hidden -PassThru); if ($c) { throw "code $c" } else { 'Terminé' } }
            'driver' {
                $c = Wait-Step (Start-Process pnputil.exe -ArgumentList "/add-driver `"$f\*.inf`" /subdirs /install" -WindowStyle Hidden -PassThru)
                if ($c -eq 3010) { $script:reboot = $true }
                if ($c -notin 0, 259, 3010) { throw "pnputil code $c" } else { 'Pilotes ajoutés' }
            }
            'winget' {
                $wg = Get-ChildItem (Join-Path $env:ProgramFiles 'WindowsApps') -Directory -Filter 'Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe' -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
                if (-not $wg) { throw 'winget absent sur ce poste' }
                $c = Wait-Step (Start-Process (Join-Path $wg.FullName 'winget.exe') -ArgumentList "install --id $($s.Id) --exact --source winget --silent --scope machine --accept-package-agreements --accept-source-agreements --disable-interactivity" -WindowStyle Hidden -PassThru)
                if ($c -eq 0) { 'Installé (dernière version)' } elseif ($c -in -1978335189, -1978335135) { 'Déjà installé' } else { throw ('winget code 0x{0:X8}' -f $c) }
            }
            'wu' {
                $se = New-Object -ComObject Microsoft.Update.Session
                $found = $se.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Software' and IsHidden=0").Updates
                $col = New-Object -ComObject Microsoft.Update.UpdateColl
                foreach ($u in $found) { if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$col.Add($u) }
                if (-not $col.Count) { 'Windows est à jour' }
                else {
                    $d = $se.CreateUpdateDownloader(); $d.Updates = $col; [void]$d.Download()
                    $i = $se.CreateUpdateInstaller(); $i.Updates = $col; $r = $i.Install()
                    if ($r.RebootRequired) { $script:reboot = $true }
                    '{0} mise(s) à jour installée(s) (résultat {1}){2}' -f $col.Count, $r.ResultCode, $(if ($r.RebootRequired) { ', redémarrage requis' })
                }
            }
            default { throw "type inconnu : $($s.Kind)" }
        }
        Add-Result $n 'OK' $s.Name $msg
    }
    catch { Add-Result $n 'Erreur' $s.Name $_.Exception.Message }
}
Out-Status $total 'fin' ''
foreach ($s in $steps) { if ($s.File) { Remove-Item -LiteralPath (Join-Path $dir $s.File) -Recurse -Force -ErrorAction SilentlyContinue } }
[IO.File]::WriteAllText((Join-Path $dir 'done.txt'), $(if ($script:reboot) { 'reboot' } else { 'ok' }), $enc)
& schtasks.exe /Delete /TN $task /F | Out-Null
'@

# Ce que le panier peut envoyer à distance (Steps) et ce qui est écarté, avec la raison (Skipped).
function Get-DeployPlan($Queue) {
    $steps = New-Object System.Collections.ArrayList; $skip = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($it in @($Queue)) {
        $n++
        $why = $null; $st = $null
        switch ($it.Type) {
            'Setup' {
                if ($it.Path -like '*.msi') { $st = @{ Kind = 'msi'; Name = $it.Name; Src = $it.Path; File = "$n`_$(Split-Path -Leaf $it.Path)" } }
                else { $why = 'installateur .exe : demande des réponses, à lancer avec l''outil sur le poste' }
            }
            'Script' {
                if ($it.Path -like '*.ps1') { $st = @{ Kind = 'ps1'; Name = $it.Name; Src = $it.Path; File = "$n`_$(Split-Path -Leaf $it.Path)" } }
                else { $st = @{ Kind = 'cmd'; Name = $it.Name; Src = $it.Path; File = "$n`_$(Split-Path -Leaf $it.Path)" } }
            }
            'Driver' { $st = @{ Kind = 'driver'; Name = $it.Name; Src = $it.Path; File = "$n`_pilotes" } }
            'Web' {
                if ($it.Path -eq 'Microsoft365') { $why = 'Microsoft 365 : édition et options choisies au lancement, à installer avec l''outil sur le poste' }
                else { $st = @{ Kind = 'winget'; Name = $it.Name; Id = $it.Path } }
            }
            'System' { if ($it.Path -eq 'Update') { $st = @{ Kind = 'wu'; Name = $it.Name } } else { $why = 'réglage Windows : questions au lancement ou compte de la session, à faire avec l''outil sur le poste' } }
            default { $why = 'favoris, raccourcis et réglages du compte : propres à la session de l''utilisateur' }
        }
        if ($st) { [void]$steps.Add($st) } else { [void]$skip.Add([pscustomobject]@{ Name = $it.Name; Why = $why }) }
    }
    [pscustomobject]@{ Steps = @($steps); Skipped = @($skip) }
}

# Envoi sur un poste (tourne à part, sans figer la fenêtre) : dossier verrouillé, fichiers, tâche planifiée lancée.
$DeploySend = {
    $share = "\\$Pc\C$"
    if (-not (Test-Path -LiteralPath "$share\Windows")) { throw "partage administratif C$ inaccessible : poste éteint ou hors réseau, ou votre compte n'est pas administrateur de ce poste" }
    $base = "$share\ProgramData\XPhare-Deploy"
    $rdir = "$base\$JobId"
    # Dossier parent : créé et verrouillé par l'outil (Administrateurs et Système seulement) ; s'il existe, il doit
    # appartenir aux administrateurs, sinon son propriétaire pourrait supprimer et remplacer le dossier de travail.
    if (-not (Test-Path -LiteralPath $base)) {
        New-Item -ItemType Directory -Path $base -ErrorAction Stop | Out-Null
        & icacls.exe $base /setowner '*S-1-5-32-544' | Out-Null
        & icacls.exe $base /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
    }
    $owner = try { (Get-Acl -LiteralPath $base).GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { '' }
    if ($owner -notin 'S-1-5-32-544', 'S-1-5-18', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
        throw "dossier $base créé par un autre compte du poste : envoi refusé par sécurité (le supprimer en administrateur, puis relancer)"
    }
    # Dossier neuf obligatoire (nom imprévisible) : un dossier créé d'avance par un utilisateur du poste resterait à lui.
    if (Test-Path -LiteralPath $rdir) { throw "dossier de travail $rdir déjà présent sur le poste : envoi refusé par sécurité" }
    New-Item -ItemType Directory -Path $rdir -ErrorAction Stop | Out-Null
    $task = "XPhare_Deploy_$JobId"
    try {
    # Réservé aux administrateurs et au système, propriété des Administrateurs : un utilisateur du poste ne peut ni
    # remplacer ni rouvrir ce que le compte Système exécutera.
    & icacls.exe $rdir /setowner '*S-1-5-32-544' | Out-Null
    $o1 = $LASTEXITCODE
    & icacls.exe $rdir /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
    if ($o1 -or $LASTEXITCODE) { throw 'droits du dossier de travail non posés sur le poste' }
    foreach ($s in $Steps) { if ($s.Src) { Copy-Item -LiteralPath $s.Src -Destination (Join-Path $rdir $s.File) -Recurse -Force -ErrorAction Stop } }
    $enc = New-Object Text.UTF8Encoding $true
    $plain = @($Steps | ForEach-Object { $h = @{}; foreach ($k in $_.Keys) { if ($k -ne 'Src') { $h[$k] = $_[$k] } }; $h })
    [IO.File]::WriteAllText((Join-Path $rdir 'steps.json'), (ConvertTo-Json -InputObject $plain -Depth 4), $enc)
    [IO.File]::WriteAllText((Join-Path $rdir 'job.ps1'), $Code, $enc)
    [IO.File]::WriteAllText((Join-Path $rdir 'task.txt'), $task, $enc)
    # Déclencheur sur un événement qu'aucune source n'écrit : la tâche ne tourne qu'au lancement demandé juste après
    # (une heure fixe la relançait en double si le panier tournait encore à cette heure-là).
    $out = & schtasks.exe /Create /S $Pc /RU SYSTEM /RL HIGHEST /SC ONEVENT /EC Application /MO "*[System[Provider[@Name='XPhare-Deploy-Jamais']]]" /TN $task /TR "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\ProgramData\XPhare-Deploy\$JobId\job.ps1" /F 2>&1
    if ($LASTEXITCODE) { throw "tâche planifiée refusée : $(($out | Out-String).Trim())" }
    $out = & schtasks.exe /Run /S $Pc /TN $task 2>&1
    if ($LASTEXITCODE) { throw "tâche non lancée : $(($out | Out-String).Trim())" }
    }
    catch {
        # Envoi interrompu : rien ne reste sur le poste du client (installateurs copiés, tâche enregistrée).
        & schtasks.exe /Delete /S $Pc /TN $task /F 2>&1 | Out-Null
        Remove-Item -LiteralPath $rdir -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
    $rdir
}

# Suivi : un moteur à part lit l'état de chaque poste toutes les 5 s (un poste qui ne répond plus ne fige rien).
$DeployWatch = {
    while (-not $S.Stop) {
        foreach ($pc in @($S.Pcs.Keys)) {
            $p = $S.Pcs[$pc]
            if ($p.Done -or -not $p.Dir) { continue }
            try {
                $st = Join-Path $p.Dir 'status.txt'; $rs = Join-Path $p.Dir 'results.txt'; $dn = Join-Path $p.Dir 'done.txt'
                if (Test-Path -LiteralPath $st) { $p.Status = [IO.File]::ReadAllText($st) }
                if (Test-Path -LiteralPath $rs) { $p.Results = @([IO.File]::ReadAllLines($rs) | Where-Object { $_ }) }
                if (Test-Path -LiteralPath $dn) { $p.Done = ([IO.File]::ReadAllText($dn)).Trim() }
                $p.Seen = Get-Date
            }
            catch { $p.Lost = $_.Exception.Message }
        }
        if (-not @($S.Pcs.Values | Where-Object { $_.Dir -and -not $_.Done }).Count -and $S.Sent) { break }
        Start-Sleep -Seconds 5
    }
}

function Start-RemoteDeploy {
    # Envoi en cours (la fenêtre reste active pendant la copie) : pas de second déploiement imbriqué.
    if ($script:DeploySending) { Show-Toast 'Envoi vers les postes en cours : attendre sa fin' 'warn'; return }
    $script:DeploySending = $true
    try {
    $queue = Get-Queue
    if (-not $queue.Count) { Show-Toast 'Panier vide : cocher d''abord ce qu''il faut installer' 'warn'; return }
    $plan = Get-DeployPlan $queue
    if (-not $plan.Steps.Count) { [void](Show-XMessage ("Rien dans ce panier ne peut être lancé à distance :`n`n" + (($plan.Skipped | ForEach-Object { "•  $($_.Name) : $($_.Why)" }) -join "`n")) 'XPhare · Lancer sur d''autres postes' 'OK' 'Warning'); return }
    $pcs = @("$(Show-XInput 'Postes à préparer, séparés par des virgules (noms ou adresses IP du réseau du client) :' 'XPhare · Lancer sur d''autres postes')" -split '[,;\s]+' | ForEach-Object { $_.Trim().Trim('\') } | Where-Object { $_ } | Sort-Object -Unique)
    if (-not $pcs.Count) { return }
    $text = "Sur $($pcs.Count) poste(s) : $($pcs -join ', ')`n`nEnvoyé et lancé sans personne devant le poste (compte Système) :`n" + (($plan.Steps | ForEach-Object { "•  $($_.Name)" }) -join "`n") +
            $(if ($plan.Skipped.Count) { "`n`nÉcarté (à faire avec l'outil sur le poste) :`n" + (($plan.Skipped | ForEach-Object { "•  $($_.Name) : $($_.Why)" }) -join "`n") }) +
            "`n`nIl faut un compte administrateur de ces postes (partage C$ et tâches planifiées à distance). Aucun redémarrage n'est lancé.`n`nLancer ?"
    if ((Show-XMessage $text 'XPhare · Lancer sur d''autres postes' 'YesNo' 'Question') -ne 'Yes') { return }
    # Mêmes contrôles qu'en local (empreintes validées, signatures) : à distance, tout tourne en compte Système.
    if (-not (Confirm-Files $queue)) { Write-Log 'Préparation à distance annulée : fichier non validé.' 'WARN'; return }
    Unblock-QueueFiles $queue
    $jobId = '{0:yyyyMMddHHmmss}_{1}' -f (Get-Date), [guid]::NewGuid().ToString('N').Substring(0, 12)
    Write-Log "Préparation à distance de $($pcs -join ', ') : $(($plan.Steps | ForEach-Object Name) -join ', ')"
    $S = [hashtable]::Synchronized(@{ Stop = $false; Sent = $false; Pcs = [hashtable]::Synchronized(@{}) })
    foreach ($pc in $pcs) { $S.Pcs[$pc] = [hashtable]::Synchronized(@{ Dir = $null; Status = ''; Results = @(); Done = $null; Error = $null; Lost = $null; Logged = $false }) }
    Show-DeployMonitor $S $plan.Steps.Count
    # Envoi poste par poste (copie des fichiers puis tâche), sans figer la fenêtre.
    foreach ($pc in $pcs) {
        $S.Pcs[$pc].Status = '0|0|envoi|'
        try {
            # Erreur rendue comme un objet (un « throw » dans l'autre espace d'exécution donnerait un message illisible).
            $send = [scriptblock]::Create("try { & { $($DeploySend.ToString()) } } catch { [pscustomobject]@{ DeployError = `$_.Exception.Message } }")
            $out = @(Invoke-InBackground -Functions @() -Variables @{ Pc = $pc; JobId = $jobId; Steps = $plan.Steps; Code = $DeployJobCode } -Script $send)
            $bad = @($out | Where-Object { $_ -is [psobject] -and $_.PSObject.Properties['DeployError'] })
            if ($bad.Count) { throw $bad[0].DeployError }
            $S.Pcs[$pc].Dir = "$($out[-1])"
            $S.Pcs[$pc].Status = ''   # envoi terminé : « lancé, en attente du poste » jusqu'au premier état
            Write-Log "  $pc : panier envoyé et lancé."
        }
        catch { $S.Pcs[$pc].Error = $_.Exception.Message; $S.Pcs[$pc].Done = 'erreur'; Write-Log "  $pc : envoi impossible : $($_.Exception.Message)" 'ERROR' }
    }
    $S.Sent = $true
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.Variables.Add((New-Object Management.Automation.Runspaces.SessionStateVariableEntry 'S', $S, ''))
    # Suivi précédent arrêté et libéré (sinon il tournerait tant que l'outil est ouvert si un poste ne répond plus).
    if ($script:DeployEngine) { $script:DeployEngine.S.Stop = $true; try { $script:DeployEngine.PS.Stop(); $script:DeployEngine.PS.Dispose(); $script:DeployEngine.RS.Dispose() } catch { Write-Log "Ancien suivi à distance non libéré : $($_.Exception.Message)" 'WARN' } }
    $rs = [runspacefactory]::CreateRunspace($iss); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs; [void]$ps.AddScript($DeployWatch.ToString()); [void]$ps.BeginInvoke()
    $script:DeployEngine = @{ PS = $ps; RS = $rs; S = $S }
    }
    finally { $script:DeploySending = $false }
}

function Show-DeployMonitor($S, [int]$Total) {
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Préparation à distance" Width="720" Height="460" WindowStartupLocation="CenterOwner" Background="#0E0E10" Foreground="#F4F4F6" FontFamily="Arial" ResizeMode="CanResizeWithGrip">
  <Grid Margin="22,16,22,16">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel>
      <StackPanel Orientation="Horizontal"><TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/><TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/></StackPanel>
      <TextBlock Text="Préparation à distance" FontSize="20" FontWeight="Bold" Margin="0,8,0,4"/>
      <TextBlock Name="Head" FontSize="12" Foreground="#9A9AA3" TextWrapping="Wrap" Margin="0,0,0,10"/>
    </StackPanel>
    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto"><StackPanel Name="Rows"/></ScrollViewer>
    <Grid Grid.Row="2" Margin="0,12,0,0">
      <TextBlock Text="Fermer cette fenêtre n'arrête rien : les postes continuent seuls, le résultat reste lisible dans C:\ProgramData\XPhare-Deploy de chaque poste." FontSize="11" Foreground="#5C5C66" TextWrapping="Wrap" Margin="0,0,120,0" VerticalAlignment="Center"/>
      <Button Name="Close" Style="{DynamicResource XGhost}" Padding="14,6" FontSize="11" HorizontalAlignment="Right"><TextBlock Text="FERMER"/></Button>
    </Grid>
  </Grid>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.Owner = $Window
    $rows = $dlg.FindName('Rows'); $ui = @{}
    foreach ($pc in @($S.Pcs.Keys | Sort-Object)) {
        $b = New-Xaml @"
<Border XMLNS Margin="0,0,0,6" Padding="12,8" CornerRadius="8" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <StackPanel><TextBlock Name="T" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6"/><TextBlock Name="B" FontSize="12" Foreground="#9A9AA3" TextWrapping="Wrap" Margin="0,3,0,0"/></StackPanel>
</Border>
"@
        [void]$rows.Children.Add($b); $ui[$pc] = @{ T = $b.FindName('T'); B = $b.FindName('B') }
    }
    $state = @{ S = $S; Ui = $ui; Total = $Total; Head = $dlg.FindName('Head'); Dlg = $dlg }
    $tm = New-Object Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromSeconds(2); $tm.Tag = $state
    $tm.Add_Tick({ param($x) Update-DeployMonitor $x.Tag; if ($x.Tag.Finished) { $x.Stop() } })
    # Fermer ne coupe que l'affichage : le minuteur continue et note le résultat de chaque poste dans le journal.
    $dlg.FindName('Close').Add_Click({ param($s) [Windows.Window]::GetWindow($s).Close() })
    Update-DeployMonitor $state
    $tm.Start()
    $dlg.Show()
}

function Update-DeployMonitor($St) {
    $S = $St.S; $doneCount = 0
    foreach ($pc in @($S.Pcs.Keys)) {
        $p = $S.Pcs[$pc]; $u = $St.Ui[$pc]
        # Job du poste arrêté avant toute installation (fichiers du panier illisibles) : échec, pas « TERMINÉ ».
        if ($p.Done -eq 'erreur' -and -not $p.Error) {
            $p.Error = 'échec sur le poste : fichiers du panier illisibles (antivirus, copie incomplète), rien installé'
            Write-Log "Préparation à distance · $pc : $($p.Error)" 'ERROR'
        }
        $parts = "$($p.Status)" -split '\|'
        $res = @($p.Results)
        $errs = @($res | Where-Object { ($_ -split '\|')[1] -eq 'Erreur' })
        if ($p.Done) { $doneCount++ }
        $u.T.Text = "$pc · " + $(if ($p.Error) { if ($p.Done -eq 'erreur') { 'ÉCHEC SUR LE POSTE' } else { 'ENVOI IMPOSSIBLE' } } elseif ($p.Done -eq 'reboot') { 'TERMINÉ · redémarrage nécessaire' } elseif ($p.Done) { 'TERMINÉ' } elseif ($parts[2] -eq 'envoi') { 'envoi des fichiers…' } elseif ($parts.Count -ge 4 -and $parts[2] -eq 'cours') { "étape $($parts[0]) sur $($parts[1]) : $($parts[3])" } elseif ($p.Dir) { 'lancé, en attente du poste…' } else { 'en attente' })
        $u.T.Foreground = Get-Brush $(if ($p.Error -or $errs.Count) { '#FF6A60' } elseif ($p.Done) { '#3FB950' } else { '#F4F4F6' })
        $u.B.Text = if ($p.Error) { $p.Error } else { ((@($res | ForEach-Object { $x = $_ -split '\|', 4; "$(if ($x[1] -eq 'OK') { '✓' } else { '✗' }) $($x[2]) : $($x[3])" }) + @(if ($p.Lost) { "poste injoignable pour le moment : $($p.Lost)" })) -join "`n") }
        # Fin d'un poste : résultat dans le journal (une fois).
        if ($p.Done -and -not $p.Logged -and -not $p.Error) {
            $p.Logged = $true
            Write-Log "Préparation à distance · $pc : $($res.Count - $errs.Count) OK, $($errs.Count) en erreur$(if ($p.Done -eq 'reboot') { ', redémarrage nécessaire' })" $(if ($errs.Count) { 'WARN' } else { 'INFO' })
            foreach ($e in $errs) { $x = $e -split '\|', 4; Write-Log "  $pc · $($x[2]) : $($x[3])" 'WARN' }
        }
    }
    $St.Head.Text = "$($S.Pcs.Count) poste(s) · $doneCount terminé(s) · $($St.Total) élément(s) par poste · état relu toutes les 5 secondes"
    if ($S.Sent -and $doneCount -eq $S.Pcs.Count) { $St.Finished = $true; Show-Toast 'Préparation à distance terminée' 'ok' }
}
#endregion
