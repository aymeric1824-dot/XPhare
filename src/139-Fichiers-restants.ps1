#region Fichiers restants d'un logiciel désinstallé : supprimés d'office, seulement dans un dossier que plus rien n'utilise
# Lancé sans question (choix du technicien) après une désinstallation réussie (AppLeftoversNow), ou à l'analyse pour une
# ligne de logiciel déjà réparé ou désinstallé qui n'est plus installé (AppLeftovers). Suppression définitive.
# Garde-fous, dans le script administrateur (« rien à faire », code 10, dès que l'un manque) :
#  - chemin complet et canonique, dans Program Files, ProgramData ou AppData du compte qui lance l'outil ; jamais Windows,
#    jamais le profil d'un autre compte, jamais sous un dossier partagé (Common Files, Microsoft, Intel…) ;
#  - logiciel absent des programmes installés (machine, compte, et autres comptes ouverts) ;
#  - dossier supprimé = celui du programme ; on ne remonte d'un niveau que si le dossier parent ne contient rien d'autre ;
#  - dossier libre : aucun logiciel installé dedans ni au-dessus, aucun dossier au nom d'un logiciel installé, aucun
#    programme lancé, service ou pilote actif, tâche planifiée active (programme ou arguments), lancement au démarrage,
#    raccourci du menu Démarrer ou du Bureau (vers un programme qui existe encore), aucun fichier de données (base,
#    messagerie, document), fichier modifié depuis moins de 7 jours (sauf juste après la désinstallation), moins de 4 Go ;
#  - tâches planifiées et services désactivés qui le visent : retirés avec lui ; suppression par « rd » (les jonctions
#    sont retirées sans suivre leur cible).
$AppLeftoverScript = $AppFinderScript + @'

if (-not (Get-Variable AfterUninstall -ErrorAction SilentlyContinue)) { $AfterUninstall = $false }
# Chemin refusé par Windows (guillemet mal fermé, caractère interdit dans une valeur lue sur le poste) : la ligne en
# cause est jointe au message, pour la retrouver dans le journal.
trap [ArgumentException] { throw "$($_.Exception.Message) (ligne : $("$($_.InvocationInfo.Line)".Trim()))" }
$rootRx = '^[A-Za-z]:\\(Program Files( \(x86\))?|ProgramData|Users\\[^\\]+\\AppData\\(Local|Roaming)(\\Programs)?)\\'
$sharedRx = '^(Common Files|WindowsApps|ModifiableWindowsApps|Microsoft.*|Windows.*|Internet Explorer|dotnet|Package Cache|Packages|Temp|Programs|Reference Assemblies|MSBuild|Uninstall Information|InstallShield Installation Information|regid\..*|Application Data|Desktop|Documents|Downloads|Start Menu|Templates|Comms|ConnectedDevicesPlatform|CrashDumps|D3DSCache|PlaceholderTileLogoFolder|Publishers|SquirrelTemp|USOShared|USOPrivate|ssh|Intel|NVIDIA|NVIDIA Corporation|AMD|Realtek|Mozilla|Google|Steam|XPhare|Application Verifier|Windows Kits|IIS|IIS Express|Npcap|WinPcap|Oracle|Java|Adobe|Apple|Dell|HP|Hewlett-Packard|Lenovo|Package Store)$'
$genericRx = '^(\d[\d.]*|bin|dll|x64|x86|lib|app|apps|application|common|core|data|tools|client|resources|release|support|service|services|update|runtime|program|programs|plugins|modules)$'
# Données de l'utilisateur (bases, messagerie, coffre de mots de passe, documents) : jamais supprimées d'office.
$dataRx = '(?i)^\.(mdb|accdb|mdf|ldf|fdb|gdb|sqlite|sqlite3|pst|ost|kdbx|docx?|xlsx?|odt|ods|pdf)$'
$maxBytes = 4GB
$recentDays = 7
function Exit-Nothing([string]$Why) { Write-Host "$Why : rien supprimé"; exit 10 }

$norm = { param($p) ([Environment]::ExpandEnvironmentVariables("$p".Trim().Trim('"')) -replace '/', '\').TrimEnd('\').ToLower() }
# Programme d'une commande. Valeur mal formée (guillemet non fermé, caractère interdit dans un chemin) : ignorée,
# Split-Path et Test-Path la refuseraient et arrêteraient tout le script.
$exeOf = { param($cmd) $c = "$cmd".Trim(); $e = if ($c -match '^"([^"]+)"') { $Matches[1] } else { $c -replace '^(.+?\.(exe|dll|sys|cmd|bat))\b.*$', '$1' }
           $e = "$e".Trim().Trim('"'); if ($e -match '[<>|"\x00-\x1f]') { '' } else { $e } }
$dirOf = { param($p) if ("$p" -match '\\') { try { Split-Path "$p" -Parent } catch { $null } } }
$exists = { param($p) try { $p -and (Test-Path -LiteralPath $p) } catch { $false } }
$isRoot = { param($p) $m = [regex]::Match("$p\", $rootRx, 'IgnoreCase'); $m.Success -and $m.Length -eq "$p\".Length }
$inside = { param($p, $d) $p -and ($p -eq $d -or $p.StartsWith("$d\")) }
$squash = { param($s) ("$s" -replace '[\s_\-\.\(\)]', '').ToLower() }

$path = [Environment]::ExpandEnvironmentVariables($FixArg.Trim().Trim('"'))
if ($path -notmatch '\\') { $s = Find-XService $path; if ($s -and $s.PathName) { $path = & $exeOf $s.PathName } }
if ($path -match '(^|\\)\.{1,2}(\\|$)' -or $path -match '/' -or $path -match '\\\\') { Exit-Nothing "« $FixArg » : chemin non canonique" }
if ($path -notmatch $rootRx -or $path -like "$env:windir\*") { Exit-Nothing "« $FixArg » : emplacement non pris en charge (hors Program Files, ProgramData, AppData)" }
if ($path -match '^[A-Za-z]:\\Users\\' -and -not $path.StartsWith("$env:USERPROFILE\", [StringComparison]::OrdinalIgnoreCase)) { Exit-Nothing "« $FixArg » : profil d'un autre compte" }
$root = [regex]::Match($path, $rootRx, 'IgnoreCase').Value.TrimEnd('\')
$dir = Split-Path $path -Parent
$segs = @(($dir.Substring([Math]::Min($root.Length, $dir.Length))).Trim('\') -split '\\' | Where-Object { $_ })
if (-not $segs.Count -or $segs[0] -match $sharedRx) { Exit-Nothing "$dir : dossier partagé entre logiciels" }
if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Exit-Nothing "Dossier $dir déjà supprimé" }

# Juste après une désinstallation, le désinstalleur peut encore tourner : jusqu'à 90 s d'attente.
for ($i = 0; $i -lt 18; $i++) {
    $inst = Find-XApp $FixArg
    $busy = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { & $inside (& $norm $_.ExecutablePath) (& $norm $dir) })
    if ((-not $inst -and -not $busy.Count) -or -not $AfterUninstall) { break }
    Start-Sleep -Seconds 5
}
if ($inst) { Exit-Nothing "$($inst.DisplayName) est encore installé" }

# Programmes installés : machine, compte actuel, et autres comptes ouverts (HKEY_USERS).
$keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'Registry::HKEY_USERS\*\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
$apps = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName)
$appPaths = @(@(foreach ($a in $apps) {
    foreach ($v in $a.InstallLocation, $a.InstallSource) { $n = & $norm $v; if ($n -match '^[a-z]:\\.+') { $n } }
    foreach ($v in $a.DisplayIcon, $a.UninstallString, $a.QuietUninstallString) {
        $n = & $norm (& $dirOf (& $exeOf ([Environment]::ExpandEnvironmentVariables("$v") -replace ',-?\d+$', '')))
        if ($n -match '^[a-z]:\\.+' -and $n -notmatch '\\(package cache|installer|installshield installation information)(\\|$)') { $n }
    }
}
# Dossiers déclarés par les produits Windows Installer (beaucoup de MSI n'ont pas de « dossier d'installation »). Lus une
# seule fois : relus pour chaque logiciel (des milliers de valeurs), ils prenaient plusieurs minutes.
$msi = Get-Item -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\Folders' -ErrorAction SilentlyContinue
if ($msi) { foreach ($v in $msi.GetValueNames()) { $n = & $norm $v; if ($n -match '^[a-z]:\\.+') { $n } } }
) | Where-Object { -not (& $isRoot $_) } | Sort-Object -Unique)
$appNames = @($apps | ForEach-Object { & $squash $_.DisplayName } | Where-Object { $_.Length -ge 4 } | Sort-Object -Unique)
$procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | ForEach-Object { & $norm $_.ExecutablePath } | Where-Object { $_ })
$svcs = @(@(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue) + @(Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue) | Where-Object PathName |
          ForEach-Object { [pscustomobject]@{ Name = $_.Name; Path = (& $norm (& $exeOf ($_.PathName -replace '^\\\?\?\\', ''))); Off = ($_.StartMode -eq 'Disabled' -and $_.State -ne 'Running') } })
$tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | ForEach-Object {
    $t = $_
    # Seulement les programmes qui existent encore : une tâche orpheline ne garde pas le dossier.
    $p = @(foreach ($a in $t.Actions) { $e = & $exeOf ([Environment]::ExpandEnvironmentVariables("$($a.Execute)")); if (& $exists $e) { & $norm $e } })
    $targs = (@($t.Actions | ForEach-Object { [Environment]::ExpandEnvironmentVariables("$($_.Arguments)") }) -join ' ').ToLower()
    [pscustomobject]@{ Task = $t; Paths = @($p | Where-Object { $_ }); Args = $targs; Off = ("$($t.State)" -eq 'Disabled') } })
$runs = @(foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'Registry::HKEY_USERS\*\Software\Microsoft\Windows\CurrentVersion\Run') {
    foreach ($item in @(Get-ItemProperty $k -ErrorAction SilentlyContinue)) { foreach ($p in $item.PSObject.Properties | Where-Object { $_.Name -notin 'PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider' }) { [Environment]::ExpandEnvironmentVariables("$($p.Value)").ToLower() } } })
$wshell = New-Object -ComObject WScript.Shell
$links = @(@(foreach ($d in "$env:ProgramData\Microsoft\Windows\Start Menu", "$env:APPDATA\Microsoft\Windows\Start Menu", "$env:PUBLIC\Desktop", [Environment]::GetFolderPath('Desktop')) {
    Get-ChildItem -LiteralPath $d -Filter *.lnk -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { try { $l = $wshell.CreateShortcut($_.FullName).TargetPath; if (& $exists $l) { & $norm $l } } catch { } } }) | Where-Object { $_ })

# Raison pour laquelle un dossier n'est pas libre, ou $null.
function Get-BusyReason([string]$Folder) {
    $d = & $norm $Folder
    foreach ($p in $appPaths) { if ((& $inside $p $d) -or $d.StartsWith("$p\")) { return "un logiciel installé s'y trouve ($p)" } }
    # Dossiers du chemin sous la racine (« Foo\bin » appartient à « Foo ») : le premier, souvent l'éditeur, ne compte
    # que s'il est le nom exact du logiciel, à la version près (« ASUS » ne garde pas tout ASUS).
    $fs = @(($Folder.Substring([Math]::Min($root.Length, $Folder.Length))).Trim('\') -split '\\' | Where-Object { $_ })
    for ($k = 0; $k -lt $fs.Count; $k++) {
        $leaf = & $squash $fs[$k]
        if ($leaf.Length -lt 4 -or $fs[$k] -match $genericRx) { continue }
        foreach ($n in $appNames) {
            $hit = if ($k -eq 0 -and $fs.Count -gt 1) { $n -match ('^' + [regex]::Escape($leaf) + '[\dv]*$') } else { $n.Contains($leaf) -or $leaf.Contains($n) }
            if ($hit) { return "porte le nom d'un logiciel installé ($n)" }
        }
    }
    $data = @(Get-ChildItem -LiteralPath $Folder -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match $dataRx } | Select-Object -First 1)
    if ($data.Count) { return "contient des données (« $($data[0].Name) ») : à vérifier à la main" }
    foreach ($p in $procs) { if ($p.StartsWith("$d\")) { return "programme lancé ($p)" } }
    foreach ($s in $svcs) { if (-not $s.Off -and $s.Path.StartsWith("$d\")) { return "service ou pilote actif ($($s.Name))" } }
    foreach ($t in $tasks) { if (-not $t.Off -and (@($t.Paths | Where-Object { & $inside $_ $d }).Count -or $t.Args.Contains("$d\") -or $t.Args.Contains("$d`""))) { return "tâche planifiée active ($($t.Task.TaskPath)$($t.Task.TaskName))" } }
    foreach ($r in $runs) { if ($r.Contains("$d\")) { return 'lancé au démarrage de Windows' } }
    foreach ($l in $links) { if (& $inside $l $d) { return "raccourci du menu Démarrer ou du Bureau ($l)" } }
    if (-not $AfterUninstall) {
        $recent = @(Get-ChildItem -LiteralPath $Folder -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-$recentDays) } | Select-Object -First 1)
        if ($recent.Count) { return "fichier modifié il y a moins de $recentDays jours ($($recent[0].Name)) : logiciel peut-être encore utilisé" }
    }
    $null
}

# Dossier du programme, puis son parent tant que celui-ci ne contient rien d'autre (jamais le dossier racine).
$why = Get-BusyReason $dir
if ($why) { Exit-Nothing "Fichiers restants gardés ($dir : $why)" }
$target = $dir
while ($true) {
    $parent = Split-Path $target -Parent
    if ((& $isRoot $parent) -or (& $norm $parent) -eq (& $norm $root)) { break }
    $others = @(Get-ChildItem -LiteralPath $parent -Force -ErrorAction SilentlyContinue | Where-Object { (& $norm $_.FullName) -ne (& $norm $target) })
    if ($others.Count -or (Get-BusyReason $parent)) { break }
    $target = $parent
}
$item = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
if (-not $item) { Exit-Nothing "Dossier $target supprimé entre-temps" }
$bytes = if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { 0 } else { [double](Get-ChildItem -LiteralPath $target -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
if ($bytes -gt $maxBytes) { Exit-Nothing ("{0} : {1:N1} Go, trop gros pour des restes de logiciel (à vérifier à la main)" -f $target, ($bytes / 1GB)) }
$t = & $norm $target

# Ce qui le visait encore, désactivé : retiré avec lui.
foreach ($x in $tasks | Where-Object { $_.Off -and (@($_.Paths | Where-Object { & $inside $_ $t }).Count -or $_.Args.Contains("$t\")) }) {
    try { Unregister-ScheduledTask -TaskName $x.Task.TaskName -TaskPath $x.Task.TaskPath -Confirm:$false -ErrorAction Stop; Write-Host "Tâche planifiée désactivée retirée : $($x.Task.TaskPath)$($x.Task.TaskName)" }
    catch { Write-Host "Tâche $($x.Task.TaskName) gardée : $($_.Exception.Message)" }
}
foreach ($s in $svcs | Where-Object { $_.Off -and $_.Path.StartsWith("$t\") }) {
    & sc.exe delete $s.Name | Out-Null
    Write-Host $(if ($LASTEXITCODE) { "Service $($s.Name) gardé (sc.exe : code $LASTEXITCODE)" } else { "Service désactivé retiré : $($s.Name)" })
}

# « rd » : une jonction ou un lien est retiré sans que sa cible soit parcourue.
& cmd.exe /d /c "rd /s /q `"$target`" >nul 2>&1"
$left = @(if (Test-Path -LiteralPath $target) { Get-ChildItem -LiteralPath $target -Recurse -Force -File -ErrorAction SilentlyContinue })
$mb = [math]::Round($bytes / 1MB, 1)
if ($left.Count) { throw "$target : $($left.Count) fichier(s) verrouillé(s) non supprimé(s) (programme encore ouvert ?) ; le reste est supprimé. Relancer après un redémarrage." }
if (Test-Path -LiteralPath $target) { throw "$target : dossier toujours présent (droits refusés ou dossier vide verrouillé) ; relancer après un redémarrage." }
Write-Host "Supprimé : $target ($mb Mo)"
'@

$DiagFixes.AppLeftovers = @{ Label = 'Supprimer les fichiers restants'; Help = 'Supprime définitivement le dossier laissé par un logiciel désinstallé, seulement s''il ne sert plus à rien (aucun logiciel installé, programme lancé, service, tâche, raccourci ou lancement au démarrage, rien de modifié depuis 7 jours), avec ses tâches et services désactivés'
    NeedsArg = $true; Admin = $AppLeftoverScript }
# Juste après une désinstallation réussie : même chose, sans la règle des 7 jours (le désinstalleur vient d'écrire),
# avec jusqu'à 90 s d'attente de la fin du désinstalleur.
$DiagFixes.AppLeftoversNow = @{ Label = 'Supprimer les fichiers restants'; Help = $DiagFixes.AppLeftovers.Help -replace ', rien de modifié depuis 7 jours', ''
    NeedsArg = $true; Admin = "`$AfterUninstall = `$true`r`n" + $AppLeftoverScript }

# Suppression des restes mise en file, sans question (choix du technicien) : cible au chemin complet dont le dossier
# existe encore ; une seule fois par séance et par cible. -AfterUninstall : juste après une désinstallation réussie.
function Request-LeftoverRemoval([string]$Target, [string]$Theme, [switch]$AfterUninstall) {
    $Target = "$Target".Trim().Trim('"')
    if ($Target -notmatch '^[A-Za-z]:\\.+\\' -or $Target -like "$env:windir\*") { return }
    if (-not (Test-Path -LiteralPath (Split-Path $Target -Parent) -PathType Container)) { return }
    $id = if ($AfterUninstall) { 'AppLeftoversNow' } else { 'AppLeftovers' }
    $same = { param($j) $j.Id -like 'AppLeftovers*' -and $j.Arg -eq $Target }
    # Une seule tentative par séance et par cible, réussie ou non : un échec n'est plus relancé à chaque analyse.
    if (-not $script:LeftoverTried) { $script:LeftoverTried = @{} }
    if ($script:LeftoverTried.ContainsKey($Target)) { return }
    if ($script:DiagDone.ContainsKey("AppLeftovers|$Target") -or $script:DiagDone.ContainsKey("AppLeftoversNow|$Target") -or @($script:DiagQueue | Where-Object { & $same $_ }).Count -or @($script:DiagRunning | Where-Object { & $same $_ }).Count) { return }
    $leaf = Get-ArgLeaf $Target
    Write-Log "  Fichiers restants de $leaf : suppression mise en file"
    if ($SelfTest) { return }
    $script:LeftoverTried[$Target] = Get-Date
    Add-DiagJob @{ Kind = 'Fix'; Id = $id; Theme = $Theme; Arg = $Target; RowLabel = "Restes de $leaf"; Name = "$($DiagFixes[$id].Label) · $leaf"; Confirmed = $true; Quiet = $true; Chain = $true }
}
#endregion
