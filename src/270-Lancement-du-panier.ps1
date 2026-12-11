#region Lancement du panier
# PC maintenu éveillé (ni veille ni extinction de l'écran) pendant le panier. Fermer le capot reste à éviter.
function Set-KeepAwake([bool]$On) {
    if (-not ('XPhare.Power' -as [type])) {
        Add-Type -Namespace XPhare -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);'
    }
    # Surveillance du réseau en cours : la veille reste coupée (un panier qui se termine ne la rétablit pas).
    if (-not $On -and $script:Mon -and -not $script:Mon.Completed) { $On = $true }
    # ES_CONTINUOUS (0x80000000) | ES_SYSTEM_REQUIRED (1) | ES_DISPLAY_REQUIRED (2)
    [void][XPhare.Power]::SetThreadExecutionState($(if ($On) { [uint32]2147483651 } else { [uint32]2147483648 }))
}

# Icône de la barre des tâches qui clignote jusqu'au retour sur la fenêtre (si elle n'est pas au premier plan).
function Send-Attention {
    if ($Window.IsActive) { return }
    try {
        if (-not ('XPhare.Flash' -as [type])) {
            Add-Type -Namespace XPhare -Name Flash -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }
[DllImport("user32.dll")] public static extern bool FlashWindowEx(ref FLASHWINFO pwfi);
'@
        }
        $f = New-Object 'XPhare.Flash+FLASHWINFO'
        $f.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($f)
        $f.hwnd = (New-Object Windows.Interop.WindowInteropHelper $Window).Handle
        $f.dwFlags = 15   # FLASHW_ALL | FLASHW_TIMERNOFG
        [void][XPhare.Flash]::FlashWindowEx([ref]$f)
    } catch {}
}

# Fin du panier : son, clignotement et notification Windows (visible même fenêtre réduite ou écran verrouillé).
function Send-EndNotification([string]$Text, [bool]$Failed) {
    try { if ($Failed) { [Media.SystemSounds]::Exclamation.Play() } else { [Media.SystemSounds]::Asterisk.Play() } } catch {}
    Send-Attention
    try {
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>XPhare · $env:COMPUTERNAME</text><text>$([Security.SecurityElement]::Escape($Text))</text></binding></visual></toast>")
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show((New-Object Windows.UI.Notifications.ToastNotification $xml))
    } catch { Write-Log "  Notification Windows non affichée : $($_.Exception.Message)" 'WARN' }
}

# Vérifications avant le panier : secteur, espace disque, Internet, redémarrage en attente.
function Test-BeforeRun($Queue) {
    $StatusText.Text = 'Vérifications avant lancement…'
    Update-UI
    $issues = @()
    Add-Type -AssemblyName System.Windows.Forms
    $power = [Windows.Forms.SystemInformation]::PowerStatus
    if ($power.PowerLineStatus -eq 'Offline') { $issues += "Sur batterie ({0:P0}) : brancher le chargeur (une mise à jour du BIOS peut être refusée, une coupure peut abîmer le poste)." -f $power.BatteryLifePercent }
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
    if ($disk.FreeSpace -and $disk.FreeSpace -lt 15GB) { $issues += "{0:N1} Go libres sur {1} : insuffisant pour des mises à jour (15 Go conseillés)." -f ($disk.FreeSpace / 1GB), $env:SystemDrive }
    $online = @($Queue | Where-Object { $_.Type -in 'Setup', 'Web' -or ($_.Type -eq 'System' -and $_.Path -in 'Update', 'OemUpdate', 'AppsUpdate', 'Repair') })
    if ($online.Count) {
        $ok = try { (Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 6).Content -match 'Microsoft Connect Test' } catch { $false }
        if (-not $ok) { $issues += "Pas d'accès à Internet : nécessaire pour $(@($online | Select-Object -First 3 | ForEach-Object Name) -join ', ')$(if ($online.Count -gt 3) { '…' })." }
    }
    if ((Test-RebootPending) -and @($Queue | Where-Object { $_.Type -in 'Setup', 'Web', 'Driver' -or $_.Path -in 'Update', 'OemUpdate' }).Count) {
        $issues += 'Un redémarrage est déjà en attente : certaines installations peuvent échouer ou demander de redémarrer.'
    }
    if (-not $issues.Count) { return $true }
    foreach ($i in $issues) { Write-Log "  Avant lancement : $i" 'WARN' }
    $answer = (Show-XMessage ("Avant de lancer :`n`n$(($issues | ForEach-Object { "•  $_" }) -join "`n`n")`n`nLancer quand même ?") ('XPhare · Vérifications') ('YesNo') ('Warning') -Countdown $(if ($script:ResumeAnswersId -or $script:StartupMode) { 30 } else { 0 }))
    $answer -eq 'Yes'
}

# Empreintes SHA-256 des fichiers validés par un technicien, dans le dossier de l'outil.
# Un fichier validé dont l'empreinte change (remplacé, modifié) est signalé avant lancement.
# Si le dossier est modifiable par tous, ce fichier aussi : la protection n'a alors de sens qu'avec le dossier sécurisé.
$HashFile = Join-Path $RootPath 'XPhare_Empreintes.csv'
$script:HashCache = @{}
function Get-ValidatedHashes {
    $m = @{}
    if (Test-Path -LiteralPath $HashFile) { foreach ($e in Import-Csv -LiteralPath $HashFile -Delimiter ';' -Encoding UTF8) { $m[$e.Fichier] = $e } }
    $m
}

# Clé d'un fichier (paniers enregistrés, reprise, empreintes) : relative au dossier de l'outil ; pour un dossier
# « Préparation POSTE » de la racine, « ..\Préparation POSTE DUPONT\… » (indépendant de la lettre de la clé).
function Get-RelativeKey([string]$Path) {
    $rel = Get-RelativePath $Path $Root
    if ($rel) { return $rel }
    foreach ($x in @($script:ExtraRoots)) {
        $r = Get-RelativePath $Path $x
        if ($r) { return "..\$(Split-Path -Leaf $x)\$r" }
        if ($Path.TrimEnd('\') -eq $x) { return "..\$(Split-Path -Leaf $x)" }
    }
    $Path
}

# SHA-256 calculé hors de l'interface (gros installateurs), mémorisé tant que le fichier ne change pas.
function Get-FileSha256([string]$Path) {
    $f = Get-Item -LiteralPath $Path -ErrorAction Stop
    $k = "$Path|$($f.Length)|$($f.LastWriteTimeUtc.Ticks)"
    if (-not $script:HashCache.ContainsKey($k)) {
        $StatusText.Text = "Calcul de l'empreinte · $($f.Name)"
        $hash = "$(Invoke-InBackground -Variables @{ P = $Path } -Script { (Get-FileHash -LiteralPath $P -Algorithm SHA256).Hash })"
        # Fichier illisible (verrouillé, clé retirée) : pas d'empreinte, et rien de retenu pour l'essai suivant.
        if ($hash -notmatch '^[0-9A-F]{64}$') { Write-Log "  Empreinte illisible : $($f.Name)" 'WARN'; return '' }
        $script:HashCache[$k] = $hash
    }
    $script:HashCache[$k]
}

function Get-CheckableFiles($Queue) { @($Queue | Where-Object { $_.Type -in 'Setup', 'Script' -and (Test-Path -LiteralPath $_.Path) }) }

function Save-ValidatedHashes($Queue) {
    $files = @(Get-CheckableFiles $Queue)
    if (-not $files.Count) { Show-Toast 'Aucun installateur ni script dans le panier' 'info'; return }
    $m = Get-ValidatedHashes
    $files = @($files | Where-Object { Get-FileSha256 $_.Path })   # fichier illisible : jamais validé sans empreinte
    if (-not $files.Count) { Show-Toast 'Aucun fichier validé : empreintes illisibles (voir le journal)' 'err'; return }
    foreach ($it in $files) {
        $m[(Get-RelativeKey $it.Path)] = [pscustomobject]@{ Fichier = (Get-RelativeKey $it.Path); SHA256 = (Get-FileSha256 $it.Path); Taille = (Get-Item -LiteralPath $it.Path).Length
                                                            Valide = (Get-Date).ToString('dd/MM/yyyy HH:mm'); Par = "$env:USERDOMAIN\$env:USERNAME" }
    }
    try {
        Write-StateCsv $HashFile @($m.Values | Sort-Object Fichier)
        Write-Log "Empreintes validées : $($files.Count) fichier(s) dans $HashFile"
        if ($script:RootWriters.Count) { Write-Log '  Attention : dossier modifiable par tous, le fichier d''empreintes aussi.' 'WARN' }
        Show-Toast "$($files.Count) fichier(s) validé(s)" 'ok'
    }
    catch { Write-Log "Empreintes non enregistrées : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Dossier en lecture seule : empreintes non enregistrées' 'err' }
    $StatusText.Text = ''
    Update-Basket
}

# Fichiers du panier marqués « venu d'Internet » (téléchargés par un navigateur, un mail, Teams ; marque gardée sur un
# disque NTFS seulement) : au lancement, Windows afficherait « Ouvrir le fichier – Avertissement de sécurité » et le
# panier attendrait un clic. Débloqués APRÈS Confirm-Files : chacun est alors signé, d'empreinte validée, ou accepté
# par le technicien. Échec (dossier en lecture seule…) : signalé, l'avertissement de Windows peut apparaître.
function Unblock-QueueFiles($Queue) {
    foreach ($it in @(Get-CheckableFiles $Queue)) {
        if (-not (Get-Item -LiteralPath $it.Path -Stream Zone.Identifier -ErrorAction SilentlyContinue)) { continue }
        try { Unblock-File -LiteralPath $it.Path -ErrorAction Stop; Write-Log "  Débloqué (fichier marqué « venu d'Internet ») : $($it.Name)" }
        catch { Write-Log "  $($it.Name) marqué « venu d'Internet », non débloqué ($($_.Exception.Message)) : Windows peut demander une confirmation à son lancement." 'WARN' }
    }
}

# Avant lancement : fichiers validés modifiés (alerte forte), puis signatures des fichiers non validés.
function Confirm-Files($Queue) {
    $files = @(Get-CheckableFiles $Queue)
    $script:AcceptedFiles = @{}
    if (-not $files.Count) { return $true }
    $StatusText.Text = 'Vérification des fichiers (empreintes et signatures)…'
    Update-UI
    $m = Get-ValidatedHashes
    $changed = @(); $changedItems = @(); $trusted = @()
    # Reprise : fichiers déjà acceptés au lancement d'origine, sans signature ou modifiés, s'ils n'ont pas changé depuis.
    $before = if ($script:ResumeAnswersId) { (Read-ResumeAnswers).Files }
    foreach ($it in $files) {
        if ($before -and $before[(Get-RelativeKey $it.Path)] -and $before[(Get-RelativeKey $it.Path)] -eq (Get-FileSha256 $it.Path)) {
            $trusted += $it; $script:AcceptedFiles[(Get-RelativeKey $it.Path)] = $before[(Get-RelativeKey $it.Path)]
            Write-Log "  Déjà accepté avant le redémarrage, inchangé : $($it.Name)"
            continue
        }
        $e = $m[(Get-RelativeKey $it.Path)]
        if (-not $e) { continue }
        if ($e.SHA256 -and (Get-FileSha256 $it.Path) -eq $e.SHA256) { $trusted += $it; Write-Log "  Empreinte conforme : $($it.Name) (validé le $($e.Valide))" }
        else { $changed += "•  $($it.Name)  (validé le $($e.Valide) par $($e.Par))"; $changedItems += $it }
    }
    if ($changed.Count) {
        $answer = (Show-XMessage ("ATTENTION : ces fichiers ont changé depuis leur validation :`n`n$($changed -join "`n")`n`nIls ont pu être remplacés : nouvelle version déposée, ou fichier malveillant.`nUne nouvelle version se valide depuis le panier (« Valider les empreintes »).`n`nLancer quand même ?") ('XPhare · Empreintes') ('YesNo') ('Stop'))
        if ($answer -ne 'Yes') { return $false }
        foreach ($c in $changed) { Write-Log "  Lancé malgré une empreinte différente : $c" 'WARN' }
        foreach ($it in $changedItems) { $script:AcceptedFiles[(Get-RelativeKey $it.Path)] = Get-FileSha256 $it.Path }
    }
    # Signatures : seulement pour les fichiers qui ne sont pas validés par empreinte.
    $unsigned = @(Get-UnsignedItems @($files | Where-Object { $trusted -notcontains $_ }))
    if ($unsigned.Count) {
        $labels = @{ NotSigned = 'non signé'; HashMismatch = 'signature invalide : fichier modifié'; NotTrusted = 'éditeur non approuvé'; UnknownError = 'signature non vérifiable'; Batch = 'script batch : ne peut pas être signé, empreinte non validée' }
        $list = ($unsigned | ForEach-Object {
            $why = if ($labels.ContainsKey($_.Status)) { $labels[$_.Status] } else { $_.Status }
            "•  $($_.Item.Name)  ($why)"
        }) -join "`n"
        $risk = if ($IsAdmin -and $script:RootWriters.Count) { "`n`nAttention : le dossier source est modifiable par tous, ces fichiers ont pu être remplacés." } else { '' }
        $answer = (Show-XMessage ("Ces éléments n'ont pas de signature numérique valide, ou ne peuvent pas en avoir :`n`n$list$risk`n`nLancer quand même ?`n(« Valider les empreintes » dans le panier évite cette question les fois suivantes.)") ('XPhare · Signatures') ('YesNo') ('Warning'))
        if ($answer -ne 'Yes') { return $false }
        foreach ($u in $unsigned) { Write-Log "  Lancé sans signature valide : $($u.Item.Name) ($($u.Status))" 'WARN'; $script:AcceptedFiles[(Get-RelativeKey $u.Item.Path)] = Get-FileSha256 $u.Item.Path }
    }
    $true
}

# Instantané du poste (logiciels et applications du Store) pris au premier lancement du panier :
# le contrôle du poste affiche ensuite ce que la préparation a ajouté, retiré ou mis à jour.
$SnapshotFile = Join-Path $env:ProgramData 'XPhare\Instantane.json'
function Get-PosteSnapshot {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $apps = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName } |
        ForEach-Object { [pscustomobject]@{ N = "$($_.DisplayName)".Trim(); V = "$($_.DisplayVersion)" } } | Sort-Object N -Unique)
    $store = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { -not $_.IsFramework -and $_.SignatureKind -ne 'System' } |
        ForEach-Object { [pscustomobject]@{ N = $_.Name; V = "$($_.Version)" } } | Sort-Object N -Unique)
    [pscustomobject]@{ Date = (Get-Date).ToString('o'); Apps = $apps; Store = $store }
}

function Save-PosteSnapshot([switch]$Force) {
    if (-not $Force -and (Test-Path -LiteralPath $SnapshotFile)) { return }
    # Un échec (droits, disque) ne doit jamais empêcher le panier de démarrer : seulement noté.
    try {
        $snap = Invoke-InBackground -Functions 'Get-PosteSnapshot' -Variables @{} -Script { Get-PosteSnapshot }
        if (-not $snap -or -not @($snap.Apps).Count) { throw 'liste des logiciels illisible' }
        New-Item -ItemType Directory -Path (Split-Path $SnapshotFile) -Force -ErrorAction SilentlyContinue | Out-Null
        Write-StateFile $SnapshotFile ($snap | ConvertTo-Json -Depth 4 -Compress)
        Grant-SessionAccess $SnapshotFile
        # Nouveau point de départ : le journal de l'intervention repart de zéro.
        Remove-Item -LiteralPath $JournalFile -Force -ErrorAction SilentlyContinue
        Write-Log "Instantané du poste enregistré ($(@($snap.Apps).Count) logiciel(s), $(@($snap.Store).Count) application(s) du Store)."
    }
    catch { Write-Log "Instantané du poste non enregistré : $($_.Exception.Message)" 'WARN' }
}

# Différences avec l'instantané : lignes du contrôle du poste.
function Get-SnapshotChanges {
    if (-not (Test-Path -LiteralPath $SnapshotFile)) { return }
    if (-not (Test-TrustedFile $SnapshotFile)) { return }   # instantané déposé par un autre compte : ignoré
    $old = try { Get-Content -LiteralPath $SnapshotFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
    if (-not $old) { return }
    $now = Invoke-InBackground -Functions 'Get-PosteSnapshot' -Variables @{} -Script { Get-PosteSnapshot }
    if (-not $now) { Write-Log 'Changements depuis l''instantané non calculés : liste des logiciels illisible.' 'WARN'; return }
    $rows = @()
    foreach ($kind in @(@('Apps', 'Logiciels'), @('Store', 'Applications du Store'))) {
        $a = @{}; foreach ($x in @($old.($kind[0]))) { $a[$x.N] = $x.V }
        $b = @{}; foreach ($x in @($now.($kind[0]))) { $b[$x.N] = $x.V }
        # Une des deux listes vide (lecture ratée d'un côté) : tout paraîtrait ajouté ou retiré.
        if (-not $a.Count -or -not $b.Count) { continue }
        $added = @($b.Keys | Where-Object { -not $a.ContainsKey($_) } | Sort-Object)
        $removed = @($a.Keys | Where-Object { -not $b.ContainsKey($_) } | Sort-Object)
        $updated = @($b.Keys | Where-Object { $a.ContainsKey($_) -and $a[$_] -ne $b[$_] } | Sort-Object | ForEach-Object { "$_ ($($a[$_]) → $($b[$_]))" })
        $rows += [pscustomobject]@{ Label = "$($kind[1]) ajoutés · $($added.Count)"; State = 'ok'; Detail = $(if ($added.Count) { $added -join ' · ' } else { 'aucun' }) }
        $rows += [pscustomobject]@{ Label = "$($kind[1]) retirés · $($removed.Count)"; State = 'ok'; Detail = $(if ($removed.Count) { $removed -join ' · ' } else { 'aucun' }) }
        $rows += [pscustomobject]@{ Label = "$($kind[1]) mis à jour · $($updated.Count)"; State = 'ok'; Detail = $(if ($updated.Count) { $updated -join ' · ' } else { 'aucun' }) }
    }
    $when = [datetime]::MinValue
    if (-not [datetime]::TryParse("$($old.Date)", [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind', [ref]$when)) { Write-Log "Instantané du poste ignoré : date illisible dans $SnapshotFile." 'WARN'; return }
    [pscustomobject]@{ Date = $when; Rows = $rows }
}

# Journal de l'intervention : chaque élément terminé, quelle que soit la fenêtre (session ou administrateur),
# avant et après redémarrage. Remis à zéro avec l'instantané : même point de départ que les changements.
$JournalFile = Join-Path $env:ProgramData 'XPhare\Intervention.csv'
# Durée lisible : « 45 s », « 3 min 05 s », « 1 h 12 ».
function Format-Duration([double]$Seconds) {
    $s = [int][math]::Round($Seconds)
    if ($s -lt 60) { return "$s s" }
    if ($s -lt 3600) { return '{0} min {1:00} s' -f [math]::Floor($s / 60), ($s % 60) }
    '{0} h {1:00}' -f [math]::Floor($s / 3600), [math]::Floor(($s % 3600) / 60)
}

function Add-JournalEntry($Item, [string]$Text, [bool]$Failed) {
    if ($SelfTest) { return }
    try {
        $new = -not (Test-Path -LiteralPath $JournalFile)
        if (-not $new -and -not (Test-TrustedFile $JournalFile)) { return }
        New-Item -ItemType Directory -Path (Split-Path $JournalFile) -Force -ErrorAction SilentlyContinue | Out-Null
        # Journal d'une version précédente, sans les colonnes de durée : réécrit avec (Export-Csv -Append refuserait).
        if (-not $new -and (Get-Content -LiteralPath $JournalFile -TotalCount 1 -Encoding UTF8) -notmatch '"Debut"') {
            $old = @(Import-Csv -LiteralPath $JournalFile -Delimiter ';' -Encoding UTF8 -ErrorAction Stop)
            Write-StateCsv $JournalFile @($old | Select-Object Date, Compte, Type, Element, Etat, Resultat, @{ n = 'Debut'; e = { '' } }, @{ n = 'Secondes'; e = { '' } })
        }
        $end = Get-Date
        $start = $Item.StartedAt
        [pscustomobject]@{ Date = $end.ToString('s'); Compte = $env:USERNAME; Type = $(if ($Types.Contains($Item.Type)) { $Types[$Item.Type].Label } else { $Item.Type }); Element = $Item.Name
                           Etat = $(if ($Failed) { 'Erreur' } else { 'OK' }); Resultat = $Text
                           Debut = $(if ($start) { ([datetime]$start).ToString('s') } else { '' })
                           Secondes = $(if ($start) { [int]($end - [datetime]$start).TotalSeconds } else { '' }) } |
            Export-Csv -LiteralPath $JournalFile -Delimiter ';' -Encoding UTF8 -NoTypeInformation -Append -ErrorAction Stop
        if ($new) { Grant-SessionAccess $JournalFile }
    }
    catch { Write-Log "Journal de l'intervention non mis à jour : $($_.Exception.Message)" 'WARN' }
}

# Durées habituelles des éléments, de poste en poste : fichier à côté de l'outil (la clé), sinon dans ProgramData.
# Une ligne par élément réussi (date, poste, clé de l'élément, secondes) ; les 3000 dernières sont gardées.
$DurationFiles = @((Join-Path $RootPath 'XPhare_Durees.csv'), (Join-Path $env:ProgramData 'XPhare\Durees.csv'))
$DurationKeep = 3000

function Add-DurationEntry($Item) {
    if (-not $Item.StartedAt) { return }
    $sec = [int]((Get-Date) - [datetime]$Item.StartedAt).TotalSeconds
    if ($sec -lt 3) { return }
    $line = '{0:s};{1};{2};{3}' -f (Get-Date), $env:COMPUTERNAME, ((Get-ItemKey $Item) -replace ';', ','), $sec
    foreach ($f in $DurationFiles) {
        try {
            New-Item -ItemType Directory -Path (Split-Path $f) -Force -ErrorAction Stop | Out-Null
            [IO.File]::AppendAllText($f, "$line`r`n", (New-Object Text.UTF8Encoding $false))
            if ((Get-Item -LiteralPath $f).Length -gt 400KB) {
                $all = [IO.File]::ReadAllLines($f)
                Write-StateFile $f ((@($all | Select-Object -Last $DurationKeep) -join "`r`n") + "`r`n")
            }
            return
        } catch { }
    }
}

# Durée habituelle (médiane des 8 dernières réussites, tous postes) par clé d'élément.
function Get-DurationStats {
    $by = @{}
    foreach ($f in $DurationFiles) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        foreach ($l in @(try { [IO.File]::ReadAllLines($f) } catch { @() })) {
            $p = $l.Split(';')
            if ($p.Count -lt 4 -or $p[3] -notmatch '^\d+$') { continue }
            if (-not $by.ContainsKey($p[2])) { $by[$p[2]] = New-Object System.Collections.ArrayList }
            [void]$by[$p[2]].Add([pscustomobject]@{ At = $p[0]; Sec = [int]$p[3] })
        }
    }
    $stats = @{}
    foreach ($k in $by.Keys) {
        # 8 plus récentes des deux fichiers (date ISO en tête de ligne : le tri du texte suit l'ordre des dates).
        $last = @($by[$k] | Sort-Object At | Select-Object -Last 8 | ForEach-Object Sec | Sort-Object)
        $stats[$k] = $last[[Math]::Floor(($last.Count - 1) / 2)]
    }
    $stats
}

function Get-ItemEstimate($Item) {
    if (-not $script:DurationStats) { return $null }
    $k = Get-ItemKey $Item
    if ($script:DurationStats.ContainsKey($k)) { $script:DurationStats[$k] } else { $null }
}

# Heure de fin estimée du panier : files en parallèle (la plus longue), fin du panier après les logiciels, nettoyage
# en dernier. $null tant que la moitié de ce qui reste n'a jamais été chronométrée.
function Get-RunEta($Run) {
    $left = @($Run.Queue | Where-Object { $_.State -in 'Pret', 'Cours' })
    if (-not $left.Count) { return $null }
    $known = 0; $lanes = @{}
    foreach ($it in $left) {
        $est = Get-ItemEstimate $it
        if ($null -ne $est) { $known++ } else { $est = 90 }
        if ($it.State -eq 'Cours' -and $it.StartedAt) { $est = [Math]::Max(30, $est - ((Get-Date) - [datetime]$it.StartedAt).TotalSeconds) }
        $l = if ($it.Type -eq 'System' -and $it.Path -eq 'CleanTemp') { 'Nettoyage' } else { Get-RunLane $it }
        $lanes[$l] = [double]$lanes[$l] + $est
    }
    if ($known * 2 -lt $left.Count) { return $null }
    $pre = 0; foreach ($k in $lanes.Keys) { if ($k -notin 'Windows Update', 'Fin', 'Nettoyage' -and $lanes[$k] -gt $pre) { $pre = $lanes[$k] } }
    $total = [Math]::Max([Math]::Max($pre, [double]$lanes['Windows Update']), $pre + [double]$lanes['Fin']) + [double]$lanes['Nettoyage']
    (Get-Date).AddSeconds($total)
}

function Get-JournalEntries {
    if (-not (Test-Path -LiteralPath $JournalFile) -or -not (Test-TrustedFile $JournalFile)) { return }
    # Ligne abîmée (coupure pendant l'écriture) ignorée : sa date illisible arrêtait le rapport et le bilan.
    @(Import-Csv -LiteralPath $JournalFile -Delimiter ';' -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Date -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$' })
}

