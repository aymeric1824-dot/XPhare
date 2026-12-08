#region Annulation des corrections
# Avant une correction qui modifie le système : relevé des valeurs de registre et des fichiers qu'elle touche, et point
# de restauration si elle le demande. Le relevé est écrit par la fenêtre administrateur dans XPhare-Admin\Annulations
# (dossier réservé aux administrateurs : un compte standard ne peut pas y glisser un faux relevé). « Annuler la
# dernière correction » remet ces valeurs, après avoir vérifié qu'elles sont bien celles prévues pour cette correction.
$UndoDir = Join-Path $AdminDir 'Annulations'
$UndoKeep = 20   # relevés gardés (les plus récents)
$UndoKinds = 'String', 'ExpandString', 'DWord', 'QWord', 'Binary', 'MultiString'

function Get-FixProtection([string]$Id) {
    $f = $DiagFixes[$Id]
    if (-not $f -or -not $f.Admin) { return $null }
    $reg = @($f.Backup | Where-Object { $_ }); $files = @($f.BackupFiles | Where-Object { $_ })
    if (-not $reg.Count -and -not $files.Count -and -not $f.Restore) { return $null }
    @{ Registry = $reg; Files = $files; Restore = [bool]$f.Restore }
}

# Script exécuté en administrateur juste avant la correction : relevé JSON, point de restauration, puis une ligne
# « fichier|état du point de restauration » ajoutée à $ResultFile.
function New-ProtectionScript([string]$Id, [string]$Label, [string]$Theme, $Protection, [string]$ResultFile) {
    $lit = { param($a) '@(' + (@($a | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', ') + ')' }
    @"
$AdminDirScript
`$undoDir = $(ConvertTo-PsLiteral $UndoDir)
if (-not (Test-Path -LiteralPath `$undoDir)) { New-Item -ItemType Directory -Path `$undoDir | Out-Null }
`$snap = [ordered]@{ Fix = $(ConvertTo-PsLiteral $Id); Label = $(ConvertTo-PsLiteral $Label); Theme = $(ConvertTo-PsLiteral $Theme); Date = (Get-Date).ToString('s'); Pc = `$env:COMPUTERNAME; Registry = @(); Files = @(); RestorePoint = '' }
foreach (`$pat in $(& $lit $Protection.Registry)) {
    `$path, `$name = `$pat -split '\|', 2
    `$keys = if (`$path.EndsWith('\*')) { @(Get-ChildItem -LiteralPath `$path.Substring(0, `$path.Length - 2) -ErrorAction SilentlyContinue | ForEach-Object { `$_.Name -replace '^HKEY_LOCAL_MACHINE', 'HKLM:' -replace '^HKEY_CURRENT_USER', 'HKCU:' }) } else { @(`$path) }
    foreach (`$k in `$keys) {
        `$e = [ordered]@{ Path = `$k; Name = `$name; Exists = `$false; Kind = ''; Value = `$null }
        `$item = Get-Item -LiteralPath `$k -ErrorAction SilentlyContinue
        if (`$item -and (`$item.GetValueNames() -contains `$name)) {
            `$e.Exists = `$true; `$e.Kind = "`$(`$item.GetValueKind(`$name))"
            `$v = `$item.GetValue(`$name, `$null, 'DoNotExpandEnvironmentNames')
            `$e.Value = if (`$e.Kind -eq 'Binary') { [Convert]::ToBase64String([byte[]]`$v) } elseif (`$e.Kind -eq 'MultiString') { @(`$v) } else { "`$v" }
        }
        `$snap.Registry += [pscustomobject]`$e
    }
}
foreach (`$p in $(& $lit $Protection.Files)) {
    `$e = [ordered]@{ Path = `$p; Exists = (Test-Path -LiteralPath `$p -PathType Leaf); Data = '' }
    if (`$e.Exists) { `$e.Data = [Convert]::ToBase64String([IO.File]::ReadAllBytes(`$p)) }
    `$snap.Files += [pscustomobject]`$e
}
if (`$$([bool]$Protection.Restore)) {
    Write-Host 'Point de restauration du système…'
    `$snap.RestorePoint = try {
        `$before = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
        Checkpoint-Computer -Description $(ConvertTo-PsLiteral "XPhare : $Label") -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue
        if (@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count -gt `$before) { 'créé' } elseif (`$before) { 'récent' } else { 'non créé' }
    } catch { 'indisponible : ' + (`$_.Exception.Message -replace '[\r\n|]+', ' ') }
}
`$file = Join-Path `$undoDir ('{0:yyyyMMdd-HHmmss}_{1}.json' -f (Get-Date), $(ConvertTo-PsLiteral $Id))
`$snap | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath `$file -Encoding UTF8
Get-ChildItem -LiteralPath `$undoDir -Filter '*.json' -File | Sort-Object Name -Descending | Select-Object -Skip $UndoKeep | Remove-Item -Force -ErrorAction SilentlyContinue
Add-Content -LiteralPath $(ConvertTo-PsLiteral $ResultFile) -Value (`$file + '|' + `$snap.RestorePoint) -Encoding UTF8
"@
}

function Write-ProtectionResult([string]$Label, [string[]]$Lines) {
    foreach ($l in $Lines | Where-Object { $_ }) {
        $file, $rp = $l -split '\|', 2
        if ($rp -eq 'créé') { Write-Log "  Point de restauration créé avant « $Label »." }
        elseif ($rp -eq 'récent') { Write-Log "  Point de restauration : Windows n'en crée qu'un par 24 h, le plus récent reste utilisable." }
        elseif ($rp) { Write-Log "  Point de restauration non créé ($rp) : la protection du système est sans doute désactivée." 'WARN' }
        if ($file) { Write-Log "  Annulable : relevé avant correction gardé ($(Split-Path -Leaf $file))." }
    }
}

# Relevés d'annulation de ce poste, du plus récent au plus ancien : File, Fix, Label, Theme, Date, RestorePoint, Count.
function Get-UndoEntries {
    if (-not (Test-Path -LiteralPath $UndoDir)) { return }
    foreach ($f in Get-ChildItem -LiteralPath $UndoDir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending) {
        if (-not (Test-TrustedFile $f.FullName)) { continue }
        $s = try { Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
        if (-not $s -or -not $DiagFixes.Contains("$($s.Fix)") -or "$($s.Pc)" -ne $env:COMPUTERNAME) { continue }
        [pscustomobject]@{ File = $f.FullName; Fix = "$($s.Fix)"; Label = "$($s.Label)"; Theme = "$($s.Theme)"; RestorePoint = "$($s.RestorePoint)"
                           Date = $(try { [datetime]$s.Date } catch { $f.LastWriteTime }); Count = @($s.Registry).Count + @($s.Files).Count }
    }
}

# Script administrateur qui remet un relevé. Seules les valeurs et fichiers déclarés par la correction sont acceptés.
function New-UndoScript([string]$File, [string]$Fix, [string[]]$AllowedRegistry, [string[]]$AllowedFiles) {
    $lit = { param($a) '@(' + (@($a | Where-Object { $_ } | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', ') + ')' }
    @"
$AdminDirScript
`$f = [IO.Path]::GetFullPath($(ConvertTo-PsLiteral $File))
`$root = [IO.Path]::GetFullPath($(ConvertTo-PsLiteral $UndoDir)).TrimEnd('\')
if ([IO.Path]::GetDirectoryName(`$f) -ne `$root) { throw 'Relevé hors du dossier protégé : annulation refusée' }
`$snap = Get-Content -LiteralPath `$f -Raw -Encoding UTF8 | ConvertFrom-Json
if ("`$(`$snap.Fix)" -ne $(ConvertTo-PsLiteral $Fix)) { throw 'Relevé d''une autre correction : annulation refusée' }
`$allowR = $(& $lit $AllowedRegistry); `$allowF = $(& $lit $AllowedFiles); `$kinds = $(& $lit $UndoKinds)
# Types vérifiés avant de toucher à quoi que ce soit : une annulation ne s'arrête pas à moitié.
foreach (`$e in @(`$snap.Registry)) { if (`$e.Exists -and `$kinds -notcontains `$e.Kind) { throw "Type de valeur refusé : `$(`$e.Kind) (rien n'a été remis)" } }
# Deux passages : tout est vérifié (liste autorisée) avant la moindre écriture, puis appliqué.
foreach (`$pass in 'check', 'apply') {
foreach (`$e in @(`$snap.Registry)) {
    `$ok = `$false
    foreach (`$a in `$allowR) {
        `$ap, `$an = `$a -split '\|', 2
        if (`$e.Name -ne `$an) { continue }
        if (`$e.Path -eq `$ap) { `$ok = `$true }
        elseif (`$ap.EndsWith('\*')) { `$pre = `$ap.Substring(0, `$ap.Length - 1); if (`$e.Path.StartsWith(`$pre, [StringComparison]::OrdinalIgnoreCase) -and `$e.Path.Substring(`$pre.Length) -notmatch '\\' -and `$e.Path.Length -gt `$pre.Length) { `$ok = `$true } }
    }
    if (-not `$ok) { throw "Valeur non prévue pour cette correction : `$(`$e.Path)\`$(`$e.Name)" }
    if (`$pass -eq 'check') { continue }
    if (`$e.Exists) {
        if (`$kinds -notcontains `$e.Kind) { throw "Type de valeur refusé : `$(`$e.Kind)" }
        if (-not (Test-Path -LiteralPath `$e.Path)) { New-Item -Path `$e.Path -Force | Out-Null }
        `$v = switch (`$e.Kind) { 'Binary' { [Convert]::FromBase64String(`$e.Value) } 'DWord' { [int]`$e.Value } 'QWord' { [long]`$e.Value } 'MultiString' { [string[]]@(`$e.Value) } default { "`$(`$e.Value)" } }
        Set-ItemProperty -LiteralPath `$e.Path -Name `$e.Name -Value `$v -Type `$e.Kind
    }
    elseif (Test-Path -LiteralPath `$e.Path) { Remove-ItemProperty -LiteralPath `$e.Path -Name `$e.Name -ErrorAction SilentlyContinue }
}
}
foreach (`$pass in 'check', 'apply') {
foreach (`$e in @(`$snap.Files)) {
    if (`$allowF -notcontains `$e.Path) { throw "Fichier non prévu pour cette correction : `$(`$e.Path)" }
    if (`$pass -eq 'check') { continue }
    if (`$e.Exists) { [IO.File]::WriteAllBytes(`$e.Path, [Convert]::FromBase64String(`$e.Data)) }
    elseif (Test-Path -LiteralPath `$e.Path -PathType Leaf) { Remove-Item -LiteralPath `$e.Path -Force }   # créé par la correction
}
}
Rename-Item -LiteralPath `$f -NewName ([IO.Path]::GetFileName(`$f) + '.annule')
"@
}

function Invoke-DiagUndo {
    if ((Test-AuditBlocked 'l''annulation') -or (Test-RunBusy)) { return }
    $u = @(Get-UndoEntries | Select-Object -First 1)
    if (-not $u.Count) { Show-Toast 'Aucune correction à annuler sur ce poste' 'info'; return }
    $u = $u[0]
    $when = '{0:dd/MM/yyyy à HH:mm}' -f $u.Date
    # Correction sans relevé (pile réseau, SMBv1) : seul le point de restauration permet de revenir en arrière.
    if (-not $u.Count) {
        $msg = "« $($u.Label) » ($when) ne se défait pas valeur par valeur.`n`n$(if ($u.RestorePoint -in 'créé', 'récent') { "Un point de restauration existe : ouvrir la Restauration du système pour y revenir ?" } else { "Aucun point de restauration n'a pu être créé. Ouvrir quand même la Restauration du système ?" })"
        if ((Show-XMessage $msg 'XPhare · Annuler la dernière correction' 'YesNo' 'Question') -eq 'Yes') { Start-Process rstrui.exe }
        return
    }
    $f = $DiagFixes[$u.Fix]
    if ((Show-XMessage "Remettre les réglages d'avant « $($u.Label) » (correction du $when) ?`n`n$($u.Count) valeur(s) ou fichier(s) relevé(s) avant la correction seront remis.$(if ($u.RestorePoint -in 'créé', 'récent') { "`nUn point de restauration existe aussi (Restauration du système)." })" 'XPhare · Annuler la dernière correction' 'YesNo' 'Question') -ne 'Yes') { return }
    Write-Log "Diagnostic · annulation : $($u.Label) (correction du $when)"
    Invoke-QueuedAction "Annulation : $($u.Label)" {
        param($u)
        $f = $DiagFixes[$u.Fix]
        $code = Invoke-Elevated (New-UndoScript $u.File $u.Fix @($f.Backup) @($f.BackupFiles)) -Plan 'Remise des réglages'
        $failed = $code -ne 0
        $text = if (-not $failed) { 'réglages d''avant remis (redémarrage parfois nécessaire)' } elseif ($script:ElevatedError) { $script:ElevatedError } else { "code $code" }
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Annulation : $($u.Label)" }) $text $failed
        if ($failed) { Update-DiagView; throw $text }
        if ($DiagThemes.Contains($u.Theme)) { Invoke-DiagTheme $u.Theme } else { Update-DiagView }
        $text
    } $u (Get-FixGroups $u.Fix)
}
#endregion
