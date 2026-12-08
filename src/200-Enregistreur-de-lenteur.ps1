#region Enregistreur de lenteur
# Processeur, mémoire et lectures/écritures chaque seconde. Un ralentissement = processeur ≥ 85 %, mémoire ≥ 90 %
# ou plus de 150 Mo/s de lectures/écritures pendant 3 s ou plus ; les programmes responsables sont notés.
function Initialize-SysCounters {
    if ('XPhareSys' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class XPhareSys {
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    public static long[] Times() { long i, k, u; GetSystemTimes(out i, out k, out u); return new long[] { i, k, u }; }
    [StructLayout(LayoutKind.Sequential)] public class MEM { public uint dwLength = 64; public uint dwMemoryLoad; public ulong t1, t2, t3, t4, t5, t6, t7; }
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx([In, Out] MEM m);
    public static uint MemLoad() { MEM m = new MEM(); GlobalMemoryStatusEx(m); return m.dwMemoryLoad; }
    [StructLayout(LayoutKind.Sequential)] public struct IO { public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes; }
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool GetProcessIoCounters(IntPtr h, out IO io);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    public static ulong IoBytes(int pid) { IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return 0; IO io; bool ok = GetProcessIoCounters(h, out io); CloseHandle(h); return ok ? io.ReadBytes + io.WriteBytes : 0; }
}
'@
}

function Show-SlowRecorder {
    if (Test-RunBusy) { return }
    $mk = { param($k, $l, $d, $c) [pscustomobject]@{ Key = $k; Label = $l; Detail = $d; Checked = $c; Enabled = $true } }
    $r = Show-ChoiceDialog 'Enregistreur de lenteur' 'Mesure le processeur, la mémoire et les lectures/écritures chaque seconde, et note les programmes responsables à chaque ralentissement. Laisser le client travailler normalement pendant la mesure.' @(
        @{ Header = 'Durée'; Single = $true; Choices = @((& $mk 5 '5 minutes' 'lenteur permanente' $false), (& $mk 15 '15 minutes' 'lenteur fréquente' $true), (& $mk 60 '1 heure' 'lenteur de temps en temps' $false), (& $mk 240 '4 heures' 'à laisser tourner pendant une demi-journée' $false)) })
    if (-not $r) { return }
    $minutes = @($r.Keys | Where-Object { $r[$_] })[0]
    if (-not $minutes) { $minutes = 15 }
    Initialize-SysCounters

    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Enregistreur de lenteur" Width="1000" SizeToContent="Height" WindowStartupLocation="CenterOwner" ResizeMode="CanMinimize"
        Background="#0E0E10" Foreground="#F4F4F6" FontFamily="Arial">
  <StackPanel Margin="26,20">
    <StackPanel Orientation="Horizontal"><TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/><TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/></StackPanel>
    <TextBlock Text="Enregistreur de lenteur" FontSize="22" FontWeight="Bold" Margin="0,10,0,0"/>
    <TextBlock Name="Info" FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,14" TextWrapping="Wrap"/>
    <StackPanel Name="Rows"/>
    <TextBlock Text="RALENTISSEMENTS" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0" Margin="0,12,0,6"/>
    <TextBox Name="Events" Height="120" IsReadOnly="True" Background="#131316" Foreground="#C8C8CE" BorderBrush="#24242A" FontFamily="Consolas" FontSize="11" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" Padding="6"/>
    <Grid Margin="0,16,0,0">
      <TextBlock Name="Verdict" FontSize="13" FontWeight="Bold" TextWrapping="Wrap" Margin="0,0,180,0" VerticalAlignment="Center"/>
      <Button Name="Stop" Style="{DynamicResource XPrimary}" HorizontalAlignment="Right"><TextBlock Name="StopText" Text="ARRÊTER"/></Button>
    </Grid>
  </StackPanel>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $series = @(@{ Key = 'Cpu'; Label = 'Processeur'; Unit = '%'; Max = 100; Limit = 85 }, @{ Key = 'Mem'; Label = 'Mémoire'; Unit = '%'; Max = 100; Limit = 90 }, @{ Key = 'Io'; Label = 'Lectures et écritures'; Unit = 'Mo/s'; Max = 300; Limit = 150 })
    foreach ($s in $series) {
        $row = New-Xaml @"
<Border XMLNS Margin="0,0,0,8" Padding="12,8" CornerRadius="8" Background="#131316" BorderBrush="#24242A" BorderThickness="1">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="260"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <StackPanel VerticalAlignment="Center" Margin="0,0,12,0">
      <TextBlock Text="$($s.Label)" FontWeight="Bold" FontSize="12.5"/>
      <TextBlock Name="Stats" FontFamily="Consolas" FontSize="10.5" Foreground="#8A8A94" Margin="0,3,0,0" TextWrapping="Wrap" Text="mesure…"/>
    </StackPanel>
    <Canvas Name="Chart" Grid.Column="1" Height="44" ClipToBounds="True" Background="#0B0B0D"/>
  </Grid>
</Border>
"@
        $s.Stats = $row.FindName('Stats'); $s.Canvas = $row.FindName('Chart'); $s.Samples = New-Object System.Collections.ArrayList; $s.Sum = 0; $s.Peak = 0; $s.Over = 0
        [void]$dlg.FindName('Rows').Children.Add($row)
    }
    $script:Rec = @{ Series = $series; Minutes = $minutes; Begin = Get-Date; Done = $false; Dialog = $dlg; Events = $dlg.FindName('Events')
                     Times = [XPhareSys]::Times(); Cpu = @{}; Io = @{}; Denied = New-Object 'System.Collections.Generic.HashSet[int]'; Last = Get-Date; Hot = 0; Cool = 0; Episode = $null; Episodes = New-Object System.Collections.ArrayList; Blame = @{}
                     Brush = @{ Ok = (Get-Brush '#3FB950'); Slow = (Get-Brush '#E3A008'); Bad = (Get-Brush '#FF4D40') } }
    foreach ($p in Get-Process) { $t = $p.TotalProcessorTime; if ($t) { $script:Rec.Cpu[$p.Id] = $t.TotalMilliseconds } else { [void]$script:Rec.Denied.Add($p.Id) }; $script:Rec.Io[$p.Id] = [XPhareSys]::IoBytes($p.Id) }
    $dlg.FindName('Info').Text = "$minutes min · une mesure par seconde · ralentissement : processeur ≥ 85 %, mémoire ≥ 90 % ou plus de 150 Mo/s de lectures/écritures pendant 3 s. Le PC ne se met pas en veille pendant la mesure."
    $tm = New-Object Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromSeconds(1)
    $tm.Add_Tick({ try { Update-SlowRecorder } catch { Write-Log "Enregistreur de lenteur : $($_.Exception.Message) · $($_.InvocationInfo.ScriptLineNumber)" 'ERROR' } })
    $script:Rec.Timer = $tm
    $dlg.FindName('Stop').Add_Click({ if ($script:Rec.Done) { $script:Rec.Dialog.Close() } else { Complete-SlowRecorder } })
    $dlg.Add_Closing({ Complete-SlowRecorder })
    $dlg.Owner = $Window
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    Write-Log "Enregistreur de lenteur : $minutes min."
    Set-KeepAwake $true
    $tm.Start()
    [void]$dlg.ShowDialog()
    Set-KeepAwake $false
}

function Update-SlowRecorder {
    $st = $script:Rec
    if ($st.Done) { return }
    $now = Get-Date
    $sec = [math]::Max(0.2, ($now - $st.Last).TotalSeconds); $st.Last = $now
    $t = [XPhareSys]::Times()
    $busy = ($t[1] - $st.Times[1]) + ($t[2] - $st.Times[2]); $idle = $t[0] - $st.Times[0]; $st.Times = $t
    $cpu = if ($busy -gt 0) { [math]::Round(100 * ($busy - $idle) / $busy) } else { 0 }
    $mem = [XPhareSys]::MemLoad()
    # Par programme : temps processeur et lectures/écritures depuis la mesure précédente.
    $cpuNow = @{}; $ioNow = @{}; $per = @{}; $ioTotal = 0
    $cores = [Environment]::ProcessorCount
    foreach ($p in Get-Process) {
        $n = $p.ProcessName
        if (-not $per[$n]) { $per[$n] = @{ C = 0; I = 0; W = 0 } }
        $per[$n].W += $p.WorkingSet64
        # Processus protégé : la lecture échoue (lentement) à chaque fois, il n'est plus interrogé.
        if ($st.Denied.Contains($p.Id)) { continue }
        $tt = $p.TotalProcessorTime
        if (-not $tt) { [void]$st.Denied.Add($p.Id) }
        if ($tt) { $cpuNow[$p.Id] = $tt.TotalMilliseconds; if ($st.Cpu.ContainsKey($p.Id)) { $per[$n].C += ($tt.TotalMilliseconds - $st.Cpu[$p.Id]) / ($sec * 10 * $cores) } }
        $io = [XPhareSys]::IoBytes($p.Id); $ioNow[$p.Id] = $io
        if ($io -and $st.Io.ContainsKey($p.Id) -and $io -ge $st.Io[$p.Id]) { $d = ($io - $st.Io[$p.Id]) / 1MB / $sec; $ioTotal += $d; $per[$n].I += $d }
    }
    $st.Cpu = $cpuNow; $st.Io = $ioNow
    $values = @{ Cpu = $cpu; Mem = [int]$mem; Io = [math]::Round($ioTotal) }

    $hot = $cpu -ge 85 -or $mem -ge 90 -or $ioTotal -ge 150
    if ($hot) { $st.Hot++; $st.Cool = 0 } else { $st.Cool++; if ($st.Cool -ge 3) { $st.Hot = 0 } }
    if ($hot -and $st.Hot -ge 3 -and -not $st.Episode) { $st.Episode = @{ From = $now.AddSeconds(-2); Cpu = 0; Mem = 0; Io = 0; Who = @{} } }
    if ($st.Episode) {
        $e = $st.Episode
        $e.Cpu = [math]::Max($e.Cpu, $cpu); $e.Mem = [math]::Max($e.Mem, $mem); $e.Io = [math]::Max($e.Io, $ioTotal)
        foreach ($n in $per.Keys) {
            if ($n -in 'Idle', 'System Idle Process', 'Memory Compression') { continue }
            # Processeur en points de %, lectures/écritures en Mo/s ; mémoire saturée : 10 points par Go occupé.
            $score = $(if ($cpu -ge 85) { $per[$n].C } else { 0 }) + $(if ($ioTotal -ge 150) { $per[$n].I / 5 } else { 0 }) + $(if ($mem -ge 90) { $per[$n].W / 1GB * 10 } else { 0 })
            if ($score -gt 0.5) { $e.Who[$n] = $e.Who[$n] + $score; $st.Blame[$n] = $st.Blame[$n] + $score }
        }
        if ($st.Cool -ge 3) { Close-SlowEpisode ([int]($now - $e.From).TotalSeconds - 3) }
    }

    $topNow = @{ Cpu = ($per.GetEnumerator() | Where-Object { $_.Name -ne 'Idle' } | Sort-Object { $_.Value.C } -Descending | Select-Object -First 2 | Where-Object { $_.Value.C -ge 1 } | ForEach-Object { '{0} {1:N0} %' -f $_.Name, $_.Value.C }) -join ', '
                 Io = ($per.GetEnumerator() | Sort-Object { $_.Value.I } -Descending | Select-Object -First 2 | Where-Object { $_.Value.I -ge 1 } | ForEach-Object { '{0} {1:N0} Mo/s' -f $_.Name, $_.Value.I }) -join ', ' }
    foreach ($s in $st.Series) {
        $v = $values[$s.Key]
        [void]$s.Samples.Add($v); $s.Sum += $v; if ($v -gt $s.Peak) { $s.Peak = $v }; if ($v -ge $s.Limit) { $s.Over++ }
        $s.Stats.Text = '{0} {1} · moy. {2:N0} · max {3}{4}' -f $v, $s.Unit, ($s.Sum / $s.Samples.Count), $s.Peak, $(if ($topNow[$s.Key]) { " · $($topNow[$s.Key])" })
        $c = $s.Canvas; $c.Children.Clear(); $w = $c.ActualWidth
        if ($w -gt 0) {
            $bw = $w / 180; $from = [math]::Max(0, $s.Samples.Count - 180)
            for ($i = $from; $i -lt $s.Samples.Count; $i++) {
                $x = $s.Samples[$i]
                $h = [math]::Max(2, [math]::Min(44, 44 * $x / $s.Max))
                $bar = New-Object Windows.Shapes.Rectangle
                $bar.Width = [math]::Max(1, $bw - 1); $bar.Height = $h
                $bar.Fill = if ($x -ge $s.Limit) { $st.Brush.Bad } elseif ($x -ge $s.Limit * 0.75) { $st.Brush.Slow } else { $st.Brush.Ok }
                [Windows.Controls.Canvas]::SetLeft($bar, ($i - $from) * $bw); [Windows.Controls.Canvas]::SetTop($bar, 44 - $h)
                [void]$c.Children.Add($bar)
            }
        }
    }
    $left = $st.Minutes * 60 - ($now - $st.Begin).TotalSeconds
    $st.Dialog.FindName('StopText').Text = 'ARRÊTER · {0}' -f $(if ($left -ge 3600) { '{0:h\:mm\:ss}' -f [TimeSpan]::FromSeconds($left) } else { '{0:mm\:ss}' -f [TimeSpan]::FromSeconds([math]::Max(0, $left)) })
    if ($left -le 0) { Complete-SlowRecorder }
}

# Ralentissement terminé (ou encore en cours à l'arrêt) : ligne horodatée avec les programmes responsables.
function Close-SlowEpisode([int]$Seconds) {
    $st = $script:Rec; $e = $st.Episode
    $what = @(); if ($e.Cpu -ge 85) { $what += "processeur $($e.Cpu) %" }; if ($e.Mem -ge 90) { $what += "mémoire $($e.Mem) %" }; if ($e.Io -ge 150) { $what += '{0:N0} Mo/s de lectures/écritures' -f $e.Io }
    $top = ($e.Who.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 3 | ForEach-Object Name) -join ', '
    $line = '{0:HH:mm:ss} · {1} s · {2} · {3}' -f $e.From, [math]::Max(3, $Seconds), ($what -join ', '), $(if ($top) { "causé par $top" } else { 'programme non identifié (processus protégé ou système)' })
    [void]$st.Episodes.Add($line)
    $st.Events.AppendText("$line`r`n"); $st.Events.ScrollToEnd()
    Write-Log "  Lenteur : $line"
    $st.Episode = $null
}

function Complete-SlowRecorder {
    $st = $script:Rec
    if (-not $st -or $st.Done) { return }
    $st.Done = $true
    $st.Timer.Stop()
    if ($st.Episode) { Close-SlowEpisode ([int]((Get-Date) - $st.Episode.From).TotalSeconds) }
    $min = [math]::Max(1, [math]::Round(((Get-Date) - $st.Begin).TotalMinutes))
    $culprits = @($st.Blame.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 3 | ForEach-Object Name)
    $cpu = $st.Series[0]; $mem = $st.Series[1]
    $verdict, $state = if ($st.Episodes.Count -and $culprits.Count) { "$($st.Episodes.Count) ralentissement(s) en $min min, surtout causé(s) par $($culprits -join ', ')", 'err' }
        elseif ($st.Episodes.Count) { "$($st.Episodes.Count) ralentissement(s) en $min min, sans programme identifiable (processus système ou protégé : lancer l'outil en administrateur)", 'warn' }
        elseif ($mem.Samples.Count -and $mem.Sum / $mem.Samples.Count -ge 80) { ('Pas de pic, mais la mémoire reste chargée (moyenne {0:N0} %) : ajouter de la mémoire ou fermer des programmes' -f ($mem.Sum / $mem.Samples.Count)), 'warn' }
        else { "Aucun ralentissement mesuré en $min min : si le client en ressent, chercher du côté du réseau, du disque (thème Performance) ou d'un logiciel précis", 'ok' }
    $rows = @(foreach ($s in $st.Series) {
        $n = [math]::Max(1, $s.Samples.Count)
        [pscustomobject]@{ Label = $s.Label; State = $(if ($s.Over / $n -gt 0.1) { 'err' } elseif ($s.Over) { 'warn' } else { 'ok' }); Fix = $null
                           Detail = 'moyenne {0:N0} {1}, max {2} {1} · au-delà du seuil {3:P0} du temps' -f ($s.Sum / $n), $s.Unit, $s.Peak, ($s.Over / $n) }
    })
    if ($st.Episodes.Count) { $rows += [pscustomobject]@{ Label = 'Ralentissements'; State = 'warn'; Fix = $null; Detail = (($st.Episodes | Select-Object -First 8) -join ' | ') + $(if ($st.Episodes.Count -gt 8) { ' …' }) } }
    $rows += [pscustomobject]@{ Label = 'Conclusion'; State = $state; Detail = $verdict; Fix = $null }
    $script:DiagResults['Recorder'] = @{ Label = "Enregistreur de lenteur · $min min"; Time = $st.Begin; Rows = $rows }
    Write-Log "Enregistreur de lenteur terminé ($min min) : $verdict" $(if ($state -eq 'ok') { 'INFO' } else { 'WARN' })
    Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Enregistreur de lenteur ($min min)" }) $verdict ($state -eq 'err')
    $v = $st.Dialog.FindName('Verdict')
    $v.Text = $verdict
    $v.Foreground = Get-Brush $(switch ($state) { 'ok' { '#3FB950' } 'warn' { '#E3A008' } default { '#FF6A60' } })
    $st.Dialog.FindName('StopText').Text = 'FERMER'
    Update-DiagView 'Recorder'
}
#endregion
