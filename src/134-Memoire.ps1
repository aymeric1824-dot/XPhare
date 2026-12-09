#region Mémoire pleine (postes de 8 Go) : fermer les logiciels choisis, réglages légers de Windows
# Jamais proposés à la fermeture : Windows, son interface, l'antivirus et cet outil.
$MemProtected = @('System', 'Idle', 'Registry', 'smss', 'csrss', 'wininit', 'winlogon', 'services', 'lsass', 'LsaIso', 'svchost', 'fontdrvhost',
    'dwm', 'Memory Compression', 'explorer', 'sihost', 'ctfmon', 'RuntimeBroker', 'ShellExperienceHost', 'StartMenuExperienceHost', 'SearchHost',
    'SearchApp', 'TextInputHost', 'conhost', 'MsMpEng', 'NisSrv', 'SecurityHealthService', 'SecurityHealthSystray', 'audiodg', 'spoolsv', 'WmiPrvSE',
    'dllhost', 'taskhostw', 'powershell', 'pwsh', 'smartscreen', 'SgrmBroker', 'MpDefenderCoreService', 'LockApp', 'ApplicationFrameHost',
    'SystemSettings', 'WUDFHost', 'dasHost', 'unsecapp', 'msiexec', 'TrustedInstaller', 'TiWorker', 'MsMpEngCP', 'Widgets', 'WidgetService', 'msedgewebview2', 'TabTip')
$MemAvPattern = '^(ekrn|egui|avp|avpui|AvastSvc|AvastUI|avgsvc|AVGUI|bdagent|vsserv|bdservicehost|SophosUI|Sophos.*|SAVService|mcshield|mfemms|ns|NortonSecurity|WRSA|SentinelAgent|SentinelUI|CSFalconService|MBAMService|mbamtray|cyserver|cytray)$'
# Réponses d'une correction « à cocher » qui n'a rien fait : pas notée comme réparée.
$FixCancelTexts = @('Annulé', 'Rien de coché', 'Aucun changement')

# Logiciels de la session ouverte qui prennent le plus de mémoire (50 Mo au moins), regroupés par nom.
function Get-MemoryHogs([int]$Max = 25) {
    $session = (Get-Process -Id $PID).SessionId
    @(Get-Process | Where-Object { $_.SessionId -eq $session -and $_.Id -ne $PID -and $MemProtected -notcontains $_.ProcessName -and $_.ProcessName -notmatch $MemAvPattern } |
        Group-Object ProcessName | ForEach-Object {
            $g = $_.Group
            $desc = $g | ForEach-Object { try { $_.MainModule.FileVersionInfo.FileDescription } catch { } } | Where-Object { $_ } | Select-Object -First 1
            [pscustomobject]@{ Name = $_.Name; Mem = ($g | Measure-Object WorkingSet64 -Sum).Sum; Count = $g.Count
                               Windows = @($g | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }).Count; Desc = "$desc" }
        } | Where-Object { $_.Mem -ge 50MB } | Sort-Object Mem -Descending | Select-Object -First $Max)
}

function Get-FreeMemoryGB { (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).FreePhysicalMemory / 1MB }

# Fenêtres fermées proprement (le logiciel peut demander d'enregistrer) ; programmes d'arrière-plan sans fenêtre arrêtés.
# Un logiciel qui garde une fenêtre ouverte (document non enregistré, question) n'est jamais forcé.
function Invoke-MemoryFree {
    $hogs = @(Get-MemoryHogs)
    if (-not $hogs.Count) { return 'Aucun logiciel de plus de 50 Mo à fermer' }
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $usedPct = if ($os) { 1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize } else { 0 }
    $choices = foreach ($h in $hogs) {
        $name = if ($h.Desc -and $h.Desc -ne $h.Name) { "$($h.Desc) ($($h.Name))" } else { $h.Name }
        $how = if ($h.Windows) { 'fenêtre ouverte : fermée proprement (il peut demander d''enregistrer)' } else { 'en arrière-plan : arrêté' }
        [pscustomobject]@{ Key = $h.Name; Label = $name; Detail = ('{0:N0} Mo{1} · {2}' -f ($h.Mem / 1MB), $(if ($h.Count -gt 1) { " ($($h.Count) processus)" }), $how); Checked = $false; Enabled = $true }
    }
    $intro = 'Mémoire utilisée : {0:P0} sur {1:N0} Go. Cocher les logiciels à fermer maintenant (demander au client). Windows, l''antivirus et cet outil ne sont pas proposés. Pour qu''ils ne se relancent pas à chaque démarrage : « Programmes au démarrage ».' -f $usedPct, ($os.TotalVisibleMemorySize / 1MB)
    $r = Show-ChoiceDialog 'Libérer la mémoire' $intro @(@{ Header = 'Du plus gourmand au moins gourmand'; Choices = @($choices) })
    if (-not $r) { return 'Annulé' }
    $sel = @($hogs | Where-Object { $r[$_.Name] })
    if (-not $sel.Count) { return 'Rien de coché' }
    $before = Get-FreeMemoryGB
    foreach ($h in $sel) {
        foreach ($p in @(Get-Process -Name $h.Name -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })) { try { [void]$p.CloseMainWindow() } catch { } }
    }
    # Jusqu'à 10 s pour se fermer (fenêtre encore là : question du logiciel, on n'y touche pas).
    $until = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $until -and @($sel | Where-Object { @(Get-Process -Name $_.Name -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }).Count }).Count) {
        Update-UI; Start-Sleep -Milliseconds 250
    }
    $closed = @(); $kept = @()
    foreach ($h in $sel) {
        $left = @(Get-Process -Name $h.Name -ErrorAction SilentlyContinue)
        if (@($left | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }).Count) { $kept += $h.Name; continue }
        $failed = $false
        foreach ($p in $left) { try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { $failed = $true } }
        if ($failed) { $kept += $h.Name } else { $closed += $h.Name }
    }
    Start-Sleep -Milliseconds 800
    $gain = [math]::Max(0, (Get-FreeMemoryGB) - $before)
    $msg = '{0:N1} Go libérés · {1} fermé(s){2}' -f $gain, $closed.Count, $(if ($kept.Count) { " · resté(s) ouvert(s) : $($kept -join ', ') (document à enregistrer ?)" })
    Write-Log "  Mémoire : fermés $($closed -join ', ') · $msg"
    $msg
}

# --- Réglages légers : animations, transparence, applications en arrière-plan (compte du client), réversibles.
$LightTweaks = @(
    @{ Path = 'Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'; Name = 'VisualFXSetting'; Value = 3; Kind = 'DWord' }
    @{ Path = 'Control Panel\Desktop\WindowMetrics'; Name = 'MinAnimate'; Value = '0'; Kind = 'String' }
    @{ Path = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarAnimations'; Value = 0; Kind = 'DWord' }
    @{ Path = 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'EnableTransparency'; Value = 0; Kind = 'DWord' }
    @{ Path = 'Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'; Name = 'GlobalUserDisabled'; Value = 1; Kind = 'DWord' }
    @{ Path = 'Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'BackgroundAppGlobalToggle'; Value = 0; Kind = 'DWord' }
)
$LightTweaksFile = Join-Path $LogDir 'XPhare_Reglages_legers.json'

# Ruche du compte du client (outil lancé avec un autre compte administrateur : celle de la session ouverte).
function Get-ClientUserHive {
    if ($script:OtherAccount) { $sid = Get-InteractiveUserSid; if ($sid) { return "Registry::HKEY_USERS\$sid" } }
    'HKCU:'
}
function Set-UserValue([string]$Key, [string]$Name, $Value, [string]$Kind) {
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
    Set-ItemProperty -LiteralPath $Key -Name $Name -Value $(if ($Kind -eq 'DWord') { [int]$Value } else { "$Value" }) -Type $Kind
}

# Un seul bouton : applique les réglages (valeurs d'avant relevées) ou, s'ils sont déjà appliqués, remet celles d'avant.
function Invoke-LightTweaks {
    $hive = Get-ClientUserHive
    if (Test-Path -LiteralPath $LightTweaksFile) {
        $saved = Get-Content -LiteralPath $LightTweaksFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ((Show-XMessage "Réglages légers appliqués le $($saved.Date).`n`nRemettre les réglages d'avant (animations, transparence, applications en arrière-plan) ?" 'XPhare · Réglages légers' 'YesNo' 'Question') -ne 'Yes') { return 'Annulé' }
        foreach ($s in @($saved.Values)) {
            $k = "$hive\$($s.Path)"
            if ($s.Exists) { Set-UserValue $k $s.Name $s.Value $s.Kind } else { Remove-ItemProperty -LiteralPath $k -Name $s.Name -ErrorAction SilentlyContinue }
        }
        Remove-Item -LiteralPath $LightTweaksFile -Force
        return 'réglages d''avant remis · effet complet à la prochaine ouverture de session'
    }
    $q = "Réglages légers pour le compte du client :`n`n•  animations et transparence coupées : Windows plus réactif`n•  applications du Store en arrière-plan coupées : moins de mémoire et de processeur`n`nRien n'est supprimé. Relancer ce bouton remet les réglages d'avant.`n`nContinuer ?"
    if ((Show-XMessage $q 'XPhare · Réglages légers' 'YesNo' 'Question') -ne 'Yes') { return 'Annulé' }
    $values = @(foreach ($t in $LightTweaks) {
        $v = (Get-ItemProperty -LiteralPath "$hive\$($t.Path)" -Name $t.Name -ErrorAction SilentlyContinue).($t.Name)
        [pscustomobject]@{ Path = $t.Path; Name = $t.Name; Kind = $t.Kind; Exists = $null -ne $v; Value = $v }
    })
    # Valeurs d'avant enregistrées d'abord : sans elles, rien n'est changé (le retour en arrière serait impossible).
    try { [IO.File]::WriteAllText($LightTweaksFile, (@{ Date = (Get-Date).ToString('dd/MM/yyyy à HH:mm'); Values = $values } | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $true)) }
    catch { throw "réglages d'avant non enregistrés ($LightTweaksFile : $($_.Exception.Message)) : rien n'est changé" }
    foreach ($t in $LightTweaks) { Set-UserValue "$hive\$($t.Path)" $t.Name $t.Value $t.Kind }
    Write-Log "  Réglages légers appliqués ($hive) ; valeurs d'avant dans $LightTweaksFile"
    'animations, transparence et applications en arrière-plan coupées · effet complet à la prochaine ouverture de session (relancer pour annuler)'
}
#endregion
