#region Bilan chiffré de l'intervention : avant / après, temps gagné, PDF, explications simples, journal des actions
# Mesures du poste prises au premier lancement de l'intervention (ProgramData\XPhare\Avant.json, gardées 24 h et
# à travers les redémarrages), comparées à la fin : santé, espace libre, programmes lancés au démarrage, durée du
# démarrage de Windows (si le poste a redémarré entre-temps). Le temps gagné compare la durée réelle des actions avec
# une estimation du temps qu'elles prendraient à la main ; il est cumulé par mois dans XPhare_Gains.csv (sur la clé).
$BaselineFile = Join-Path $env:ProgramData 'XPhare\Avant.json'
$BaselineMaxHours = 24
$GainsFiles = @((Join-Path $RootPath 'XPhare_Gains.csv'), (Join-Path $env:ProgramData 'XPhare\Gains.csv'))
$PdfTimeoutSec = 60
# Minutes estimées pour faire la même chose à la main, par type d'action du journal (libellés de $Types).
$ManualMinutes = @{ 'Logiciels' = 8; 'Logiciels Internet' = 8; 'Pilotes' = 10; 'Scripts' = 4; 'Raccourcis' = 1; 'Favoris Chrome' = 2
                    'Configuration Windows' = 3; 'Diagnostic' = 12 }
$ManualMinutesDefault = 3
$ManualMinutesPerAnalysis = 5   # un thème de diagnostic analysé (journaux, services, disque…) vérifié à la main

# --- Mesures du poste -----------------------------------------------------------------------------------------
# Programmes lancés à l'ouverture de session (Run et dossiers Démarrage), sans ceux désactivés dans le Gestionnaire des tâches.
function Get-StartupCount {
    $n = 0
    $approved = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    foreach ($hive in @(@('HKLM:', 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'Run'), @('HKLM:', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'Run32'),
                        @('HKCU:', 'Software\Microsoft\Windows\CurrentVersion\Run', 'Run'))) {
        $p = Get-ItemProperty -LiteralPath "$($hive[0])\$($hive[1])" -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        $off = Get-ItemProperty -LiteralPath "$($hive[0])\$approved\$($hive[2])" -ErrorAction SilentlyContinue
        foreach ($v in $p.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }) {
            $flag = if ($off) { $off.($v.Name) } else { $null }
            if ($flag -is [byte[]] -and $flag.Length -and ($flag[0] -band 1)) { continue }   # 03 = désactivé
            $n++
        }
    }
    foreach ($d in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
        $n += @(Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini').Count
    }
    $n
}

# Dernière durée de démarrage mesurée par Windows (journal Diagnostics-Performance, événement 100), ou $null.
function Get-LastBootMeasure {
    $e = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1 -ErrorAction SilentlyContinue
    if (-not $e) { return $null }
    $ms = @(([xml]$e.ToXml()).Event.EventData.Data | Where-Object Name -eq 'BootTime')[0].'#text'
    if ("$ms" -notmatch '^\d+$') { return $null }
    @{ Seconds = [math]::Round([int64]$ms / 1000); Date = $e.TimeCreated }
}

function Get-PosteMetrics {
    $drive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
    $boot = Get-LastBootMeasure
    [pscustomobject]@{
        Date = Get-Date; Pc = $env:COMPUTERNAME
        FreeGB = if ($drive) { [math]::Round($drive.FreeSpace / 1GB, 1) } else { $null }
        StartupCount = Get-StartupCount
        BootSeconds = if ($boot) { $boot.Seconds } else { $null }
        BootDate = if ($boot) { $boot.Date } else { $null }
    }
}

# Mesures de départ lues (même poste, moins de $BaselineMaxHours heures), ou $null.
function Read-SessionBaseline {
    if (-not (Test-Path -LiteralPath $BaselineFile)) { return $null }
    try { $b = Get-Content -LiteralPath $BaselineFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { return $null }
    $d = [datetime]::MinValue
    if ($b.Pc -ne $env:COMPUTERNAME -or -not [datetime]::TryParse("$($b.Date)", [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind', [ref]$d)) { return $null }
    if (((Get-Date) - $d).TotalHours -ge $BaselineMaxHours) { return $null }
    [pscustomobject]@{ Date = $d; Pc = $b.Pc; FreeGB = $b.FreeGB; StartupCount = $b.StartupCount; BootSeconds = $b.BootSeconds
                       BootDate = if ($b.BootDate) { [datetime]::Parse("$($b.BootDate)", [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind') } else { $null } }
}

# Au lancement : mesures de départ prises si l'intervention commence (aucune récente), sinon reprises.
function Save-SessionBaseline([switch]$Force) {
    $script:SessionBaseline = if ($Force) { $null } else { Read-SessionBaseline }
    if ($script:SessionBaseline) { return }
    $m = @(Invoke-InBackground -Functions 'Get-StartupCount', 'Get-LastBootMeasure', 'Get-PosteMetrics' -Variables @{} -Script { Get-PosteMetrics })[0]
    if (-not $m) { return }
    $script:SessionBaseline = $m
    try {
        New-Item -ItemType Directory -Path (Split-Path $BaselineFile) -Force -ErrorAction Stop | Out-Null
        $out = [ordered]@{ Date = $m.Date.ToString('o'); Pc = $m.Pc; FreeGB = $m.FreeGB; StartupCount = $m.StartupCount; BootSeconds = $m.BootSeconds
                           BootDate = if ($m.BootDate) { $m.BootDate.ToString('o') } else { $null } }
        Write-StateFile $BaselineFile ($out | ConvertTo-Json -Compress)
        Write-Log ("Mesures de départ : {0} Go libres, {1} programme(s) au démarrage{2}." -f $m.FreeGB, $m.StartupCount, $(if ($m.BootSeconds) { ", démarrage en $(Format-Duration $m.BootSeconds)" }))
    }
    catch { Write-Log "Mesures de départ non enregistrées (gardées pour cette fenêtre) : $($_.Exception.Message)" 'WARN' }
}

# --- Avant / après ----------------------------------------------------------------------------------------------
# Lignes du bilan : Label, Before, After, Delta (texte), Better ($true, $false ou $null si inchangé).
function Measure-BeforeAfter($Before, $Now, $sante) {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($l, $b, $a, $d, $better) [void]$rows.Add([pscustomobject]@{ Label = $l; Before = $b; After = $a; Delta = $d; Better = $better }) }
    if ($sante -and $null -ne $sante.First) {
        $d = [int]$sante.Now - [int]$sante.First
        if ($d) { & $add 'Santé du poste' "$($sante.First) / 100" "$($sante.Now) / 100" ('{0:+0;-0} points' -f $d) ($d -gt 0) }
    }
    if ($Before -and $null -ne $Before.FreeGB -and $null -ne $Now.FreeGB) {
        $d = [math]::Round($Now.FreeGB - $Before.FreeGB, 1)
        if ([math]::Abs($d) -ge 0.1) { & $add "Espace libre sur le disque $env:SystemDrive" ('{0:0.0} Go' -f $Before.FreeGB) ('{0:0.0} Go' -f $Now.FreeGB) ('{0:+0.0;-0.0} Go' -f $d) ($d -gt 0) }
    }
    if ($Before -and $null -ne $Before.StartupCount -and $null -ne $Now.StartupCount -and $Before.StartupCount -ne $Now.StartupCount) {
        $d = $Now.StartupCount - $Before.StartupCount
        & $add 'Programmes lancés au démarrage' "$($Before.StartupCount)" "$($Now.StartupCount)" ('{0:+0;-0}' -f $d) ($d -lt 0)
    }
    if ($Before -and $Before.BootSeconds -and $Now.BootSeconds -and $Now.BootDate -and $Now.BootDate -gt $Before.Date) {
        $d = $Now.BootSeconds - $Before.BootSeconds
        $pct = [math]::Round(100 * $d / $Before.BootSeconds)
        & $add 'Durée du démarrage de Windows' (Format-Duration $Before.BootSeconds) (Format-Duration $Now.BootSeconds) $(if ($pct) { '{0:+0;-0} %' -f $pct } else { 'inchangée' }) $(if ($pct) { $d -lt 0 } else { $null })
    }
    if ($sante -and @($sante.Fixed).Count) { & $add 'Problèmes réglés' '' "$(@($sante.Fixed).Count)" '' $true }
    @($rows)
}

function ConvertTo-BeforeAfterHtml($Rows) {
    if (-not @($Rows).Count) { return '' }
    $h = { param($s) ConvertTo-HtmlText "$s" }
    $cards = foreach ($r in $Rows) {
        $c = if ($r.Better -eq $true) { '#2E9E46' } elseif ($r.Better -eq $false) { '#D93025' } else { '#666' }
        $value = if ("$($r.Before)") { "$(& $h $r.Before) <span style=`"color:#999`">&#8594;</span> <b>$(& $h $r.After)</b>" } else { "<b>$(& $h $r.After)</b>" }
        "<div class=`"ba`"><div class=`"bl`">$(& $h $r.Label)</div><div class=`"bv`">$value</div><div style=`"color:$c;font-weight:700`">$(& $h $r.Delta)</div></div>"
    }
    '<style>.bas{display:flex;flex-wrap:wrap;gap:10px;margin:8px 0}.ba{flex:1 1 200px;border:1px solid #ddd;border-radius:10px;padding:10px 14px}.bl{font-size:12px;color:#666}.bv{font-size:20px;margin:2px 0}</style>' +
        '<div class="bas">' + ($cards -join '') + '</div>'
}

# --- Temps gagné ------------------------------------------------------------------------------------------------
# Minutes à la main (estimation) et minutes réelles des actions de l'intervention. $Works : lignes du journal.
function Measure-TimeSaved($Works, [int]$Analyses) {
    $manual = [double]($Analyses * $ManualMinutesPerAnalysis)
    $tool = 0.0
    foreach ($w in @($Works | Where-Object { $_.Etat -eq 'OK' })) {
        $manual += $(if ($ManualMinutes.ContainsKey("$($w.Type)")) { $ManualMinutes["$($w.Type)"] } else { $ManualMinutesDefault })
        if ("$($w.Secondes)" -match '^\d+$') { $tool += [int]$w.Secondes / 60 }
    }
    $tool = [math]::Ceiling($tool)
    [pscustomobject]@{ Manual = [int]$manual; Tool = [int]$tool; Saved = [int][math]::Max(0, $manual - $tool) }
}

# « 1 h 05 » ou « 25 min ».
function Format-Minutes([int]$Minutes) { if ($Minutes -ge 60) { '{0} h {1:00}' -f [math]::Floor($Minutes / 60), ($Minutes % 60) } else { "$Minutes min" } }

# Dossier où l'on peut écrire (clé en lecture seule, dossier protégé) : essai réel, fichier aussitôt supprimé.
function Test-DirWritable([string]$Dir) {
    $probe = Join-Path $Dir ('.xphare-essai-{0}' -f [guid]::NewGuid().ToString('N'))
    try { [IO.File]::WriteAllText($probe, ''); Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue; $true } catch { $false }
}

function Get-GainsFile {
    foreach ($f in $GainsFiles) {
        $dir = Split-Path $f
        if ((Test-Path -LiteralPath $dir) -and (Test-DirWritable $dir)) { return $f }
    }
    $null
}

# Une ligne par intervention (même séance = ligne remplacée) : cumul du mois sans compter deux fois.
function Save-TimeSaved($Saved, [datetime]$SessionStart, [string]$Ticket) {
    $file = Get-GainsFile
    if (-not $file) { return }
    $id = '{0}_{1:yyyyMMddHHmmss}' -f $env:COMPUTERNAME, $SessionStart
    $rows = @(if (Test-Path -LiteralPath $file) { Import-Csv -LiteralPath $file -Delimiter ';' -Encoding UTF8 -ErrorAction Stop | Where-Object Session -ne $id })
    $rows += [pscustomobject]@{ Session = $id; Date = (Get-Date).ToString('s'); Poste = $env:COMPUTERNAME; Ticket = $Ticket; MinutesManuelles = $Saved.Manual; MinutesOutil = $Saved.Tool }
    Write-StateCsv $file $rows
}

# Minutes gagnées et nombre d'interventions du mois de $When, tous les fichiers de gains réunis (clé et poste).
function Get-MonthlyTimeSaved([datetime]$When = (Get-Date)) {
    $seen = @{}; $total = 0
    foreach ($f in $GainsFiles | Where-Object { Test-Path -LiteralPath $_ }) {
        foreach ($r in @(Import-Csv -LiteralPath $f -Delimiter ';' -Encoding UTF8 -ErrorAction SilentlyContinue)) {
            $d = [datetime]::MinValue
            if ($seen.ContainsKey($r.Session) -or -not [datetime]::TryParse("$($r.Date)", [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d) -or
                "$($r.MinutesManuelles)" -notmatch '^\d{1,6}$' -or "$($r.MinutesOutil)" -notmatch '^\d{1,6}$' -or $d.Year -ne $When.Year -or $d.Month -ne $When.Month) { continue }
            $seen[$r.Session] = $true
            $total += [math]::Max(0, [int]$r.MinutesManuelles - [int]$r.MinutesOutil)
        }
    }
    [pscustomobject]@{ Minutes = $total; Count = $seen.Count }
}

# Bilan de la séance en cours : mesures, avant / après, temps gagné (enregistré), cumul du mois.
function Get-InterventionBalance {
    $now = @(Invoke-InBackground -Functions 'Get-StartupCount', 'Get-LastBootMeasure', 'Get-PosteMetrics' -Variables @{} -Script { Get-PosteMetrics })[0]
    $sante = if ($script:DiagResults.Count) { Measure-DiagProgress $script:DiagFirst $script:DiagResults } else { $null }
    # Intervention commencée aux mesures de départ (gardées à travers les redémarrages), sinon à l'ouverture de l'outil.
    $since = if ($script:SessionBaseline) { $script:SessionBaseline.Date } else { $script:DiagSessionStart }
    $works = @(Get-JournalEntries | Where-Object { $_.Date -match '^\d{4}-' -and [datetime]$_.Date -ge $since })
    $saved = Measure-TimeSaved $works $script:DiagResults.Count
    try { Save-TimeSaved $saved $since $script:TicketNumber } catch { Write-Log "Temps gagné non enregistré : $($_.Exception.Message)" 'WARN' }
    try { Save-CurrentVisit $since $(if ($now) { $now.FreeGB }) } catch { Write-Log "Visite non notée : $($_.Exception.Message)" 'WARN' }
    [pscustomobject]@{ Rows = @(Measure-BeforeAfter $script:SessionBaseline $now $sante); Saved = $saved; Month = Get-MonthlyTimeSaved }
}

function ConvertTo-TimeSavedHtml($Balance) {
    if (-not $Balance -or $Balance.Saved.Saved -le 0) { return '' }
    $m = $Balance.Month
    "<p class=`"meta`">Temps gagné grâce à l'outil (estimation) : <b>$(Format-Minutes $Balance.Saved.Saved)</b> " +
        "(environ $(Format-Minutes $Balance.Saved.Manual) à la main, $(Format-Minutes $Balance.Saved.Tool) d'actions automatiques)" +
        "$(if ($m.Count -gt 1) { " · ce mois-ci : $(Format-Minutes $m.Minutes) sur $($m.Count) interventions" }).</p>"
}

# --- Explications en langage clair (page pour le client) ---------------------------------------------------------
$PlainExplanations = @(
    @{ Match = 'place libre'; Text = 'Le disque se remplit vite : sans ménage, il sera bientôt plein.' }
    @{ Match = 'configuration du pare-feu illisible'; Text = 'Le pare-feu n''a pas pu relire ses réglages à un moment : le plus souvent sans conséquence, à surveiller.' }
    @{ Match = 'installation qui échoue|échoue et se relance'; Text = 'Un logiciel n''arrive pas à s''installer ou à se mettre à jour et réessaie en boucle : il faut le réparer ou le désinstaller.' }
    @{ Match = 'smb ?v?1|protocole smb'; Text = 'Un ancien protocole de partage de fichiers, utilisé par certains virus, est encore actif.' }
    @{ Match = 'arrêts? brutaux|bouton marche|redémarré par|arrêt inattendu|coupure de courant'; Text = 'L''ordinateur s''est éteint ou a redémarré sans passer par l''arrêt normal : risque de fichiers abîmés.' }
    @{ Match = 'service arrêté|plantages? de|ne répond plus'; Text = 'Un programme ou un composant de Windows s''est arrêté de façon anormale.' }
    @{ Match = 'secure boot|démarrage sécurisé'; Text = 'Une mise à jour de la protection du démarrage de Windows est en attente.' }
    @{ Match = 'espace (libre|disque)|disque (presque )?plein|stockage'; Text = 'Le disque est presque plein : l''ordinateur ralentit et les mises à jour peuvent échouer.' }
    @{ Match = 'smart|secteur|disque.*(fatigu|usé|défaill)|santé du disque'; Text = 'Le disque montre des signes d''usure : à remplacer avant qu''il ne lâche, en sauvegardant vos fichiers.' }
    @{ Match = 'batterie'; Text = 'La batterie tient moins longtemps qu''à l''origine : c''est de l''usure normale.' }
    @{ Match = 'windows update|mises? à jour (de sécurité|de windows|en attente|manquantes?)|correctif'; Text = 'Des mises à jour de sécurité manquent : elles protègent contre les virus et les piratages.' }
    @{ Match = 'antivirus|defender|menace'; Text = 'La protection contre les virus n''est pas complète.' }
    @{ Match = 'pare-feu|firewall'; Text = 'Le pare-feu, qui filtre les connexions venant d''Internet, n''est pas complètement actif.' }
    @{ Match = 'sauvegarde|backup|historique des fichiers'; Text = 'Vos fichiers ne sont pas (ou plus) sauvegardés : en cas de panne ou de virus, ils seraient perdus.' }
    @{ Match = 'mémoire vive|\bram\b'; Text = 'La mémoire de l''ordinateur est souvent pleine : il ralentit quand plusieurs programmes sont ouverts.' }
    @{ Match = 'démarrage|au lancement|ouverture de session'; Text = 'Trop de programmes se lancent avec l''ordinateur : il met plus de temps à être prêt.' }
    @{ Match = 'imprimante|impression|spouleur'; Text = 'L''impression ne fonctionne pas comme prévu.' }
    @{ Match = 'wi-?fi|réseau|dns|internet|connexion'; Text = 'La connexion au réseau ou à Internet n''est pas stable.' }
    @{ Match = 'pilote|driver'; Text = 'Un composant de l''ordinateur n''a pas le bon logiciel de fonctionnement (pilote).' }
    @{ Match = 'bitlocker|chiffrement'; Text = 'Le disque n''est pas chiffré : en cas de vol, vos données seraient lisibles.' }
    @{ Match = 'mot de passe|compte administrateur|session'; Text = 'Un réglage de compte ou de mot de passe affaiblit la sécurité.' }
    @{ Match = 'température|surchauffe|ventilat'; Text = 'L''ordinateur chauffe trop : un nettoyage de la poussière peut être nécessaire.' }
    @{ Match = 'outlook|messagerie|office'; Text = 'La messagerie ou la suite bureautique rencontre un problème.' }
    @{ Match = 'erreur.*(système|critique)|écran bleu'; Text = 'Windows a rencontré des arrêts ou des erreurs graves récemment.' }
)
# Le libellé décide d'abord (le détail cite souvent d'autres mots : « mise à jour automatique », « pilote »…).
function Get-PlainExplanation([string]$Label, [string]$Detail) {
    foreach ($text in @($Label, "$Label $Detail")) {
        foreach ($r in $PlainExplanations) { if ($text -match "(?i)$($r.Match)") { return $r.Text } }
    }
    ''
}

# --- PDF ----------------------------------------------------------------------------------------------------------
# Navigateur capable d'imprimer en PDF sans fenêtre (Edge est sur tous les Windows 10/11 récents, sinon Chrome).
function Find-PdfBrowser {
    foreach ($p in @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
                     "$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe")) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    $null
}

# Page HTML imprimée en PDF à côté d'elle (même nom), sans toucher au profil du navigateur de l'utilisateur.
function ConvertTo-PdfFile([string]$HtmlPath) {
    $browser = Find-PdfBrowser
    if (-not $browser) { Write-Log 'PDF non créé : ni Edge ni Chrome sur ce poste (la page HTML s''imprime en PDF).' 'WARN'; return $null }
    $pdf = [IO.Path]::ChangeExtension($HtmlPath, '.pdf')
    $profileDir = Join-Path $env:TEMP ('XPhare_pdf_{0}' -f [guid]::NewGuid().ToString('N'))
    $r = @(Invoke-InBackground -Functions @() -Variables @{ B = $browser; Html = $HtmlPath; Pdf = $pdf; Prof = $profileDir; T = $PdfTimeoutSec } -Script {
        try {
            $uri = ([Uri]$Html).AbsoluteUri
            $a = "--headless --disable-gpu --no-first-run --no-pdf-header-footer --user-data-dir=`"$Prof`" --print-to-pdf=`"$Pdf`" `"$uri`""
            $p = Start-Process -FilePath $B -ArgumentList $a -WindowStyle Hidden -PassThru
            if (-not $p.WaitForExit($T * 1000)) { try { $p.Kill() } catch { }; return 'délai dépassé' }
            if (Test-Path -LiteralPath $Pdf) { '' } else { "aucun fichier produit (code $($p.ExitCode))" }
        }
        catch { $_.Exception.Message }
        finally { Remove-Item -LiteralPath $Prof -Recurse -Force -ErrorAction SilentlyContinue }
    })
    if ($r.Count -and $r[0]) { Write-Log "PDF non créé ($HtmlPath) : $($r[0])" 'WARN'; return $null }
    Write-Log "PDF : $pdf"
    $pdf
}

# --- Journal des actions (preuve) ---------------------------------------------------------------------------------
# Tout ce que l'outil a fait sur le poste depuis le début de l'intervention, horodaté, avec le compte utilisé, en
# CSV et en page imprimable. L'empreinte SHA-256 du CSV, notée dans la page et dans le journal de l'outil, permet de
# montrer plus tard que le fichier n'a pas été modifié.
function Export-ActionJournal {
    $rows = @(Get-JournalEntries)
    if (-not $rows.Count) { Show-Toast 'Aucune action enregistrée pour cette intervention' 'info'; return }
    $base = Join-Path $LogDir ('Journal_Actions_{0}_{1:yyyyMMdd_HHmm}' -f $env:COMPUTERNAME, (Get-Date))
    try {
        $rows | Select-Object Date, Compte, Type, Element, Etat, Resultat, Debut, Secondes | Export-Csv -LiteralPath "$base.csv" -Delimiter ';' -Encoding UTF8 -NoTypeInformation -ErrorAction Stop
        $hash = (Get-FileHash -LiteralPath "$base.csv" -Algorithm SHA256).Hash
        $h = { param($s) ConvertTo-HtmlText "$s" }
        $lines = foreach ($r in $rows) { "<tr><td>$(& $h ("$($r.Date)" -replace 'T', ' '))</td><td>$(& $h $r.Compte)</td><td>$(& $h $r.Type)</td><td>$(& $h $r.Element)</td><td>$(& $h $r.Resultat)</td><td>$(& $h $r.Etat)</td></tr>" }
        $html = @"
<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Journal des actions · $(& $h $env:COMPUTERNAME)</title><style>
body{font-family:Segoe UI,Arial,sans-serif;color:#1d1d22;margin:32px auto;max-width:1000px;padding:0 20px;font-size:13px}
h1{font-size:24px;margin:4px 0} .brand{font-weight:700;font-size:13px;letter-spacing:.1em;color:#0067C0} .meta{color:#666}
table{border-collapse:collapse;width:100%;margin-top:14px} td,th{border-bottom:1px solid #eee;padding:5px 7px;text-align:left;vertical-align:top} th{background:#f6f6f8}
code{font-size:11px;word-break:break-all}
</style></head><body><div class="brand">$(& $h $Brand.Name.ToUpper())</div><h1>Journal des actions</h1>
<div class="meta">Poste $(& $h $env:COMPUTERNAME) · exporté le $('{0:dd/MM/yyyy à HH:mm}' -f (Get-Date)) · $($rows.Count) action(s) · XPhare $ToolVersion</div>
<table><tr><th>Date et heure</th><th>Compte</th><th>Type</th><th>Action</th><th>Résultat</th><th>État</th></tr>$($lines -join '')</table>
<p class="meta">Fichier de données : $(& $h (Split-Path -Leaf "$base.csv")) · empreinte SHA-256 : <code>$hash</code><br>
Une empreinte différente signifie que le fichier a été modifié après l'export.</p></body></html>
"@
        [IO.File]::WriteAllText("$base.html", (ConvertTo-BrandHtml $html), (New-Object Text.UTF8Encoding $true))
        Write-Log "Journal des actions exporté : $base.html (données $base.csv, SHA-256 $hash)"
        if (-not $script:TroubleQuiet -and -not $SelfTest) { Start-Process "$base.html" }
        "$base.html"
    }
    catch { Write-Log "Journal des actions non exporté : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Journal des actions non exporté (voir le journal)' 'err' }
}
#endregion
