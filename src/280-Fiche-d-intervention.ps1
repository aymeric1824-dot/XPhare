#region Fiche d'intervention
# Page HTML autonome, à imprimer ou enregistrer en PDF depuis le navigateur : poste, travaux réalisés (journal),
# logiciels ajoutés ou retirés, contrôle du poste et diagnostic. Client, intervenant, observations : saisis dans la page.
$SheetDir = Join-Path $WorkDir 'Fiches'
# Copie de la fiche pour Mes cours dans le dossier de l'outil (la clé USB) : rapportée au bureau avec la clé.
$FicheKeyDir = Join-Path $RootPath 'Fiches'

# Outil lancé depuis le PC (C:\Utilitaires…) : la fiche part aussi sur la clé de l'outil si elle est branchée, dans
# <dossier de l'outil sur la clé>\Fiches (clés : Get-KeyToolDirs).
function Get-KeyFicheDirs {
    $self = "$RootPath".TrimEnd('\')
    @(Get-KeyToolDirs | Where-Object { $_ -ne $self } | ForEach-Object { Join-Path $_ 'Fiches' })
}

# Fiches restées sur ce poste (outil lancé sans clé) : copiées sur la clé dès qu'elle est là (au lancement de l'outil).
# Copie à l'identique : Mes cours, qui retient les fiches par leur empreinte, ne propose pas deux fois une fiche déjà
# importée. Une fiche plus ancienne du même poste et du même jour est remplacée, comme à l'écriture.
function Sync-FichesToKeys {
    $rx = '^(.+)-XPhare-(\d{8})-\d{4}\.txt$'
    $src = @(Get-ChildItem -LiteralPath $SheetDir -Filter '*-XPhare-*.txt' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $rx -and $_.LastWriteTime -gt (Get-Date).AddDays(-30) })
    if (-not $src.Count) { return }
    $targets = @(Get-KeyFicheDirs)
    # Outil lancé depuis la clé elle-même : son dossier Fiches rattrape aussi ce qui était resté sur le poste.
    if (Test-ToolOnKey) { $targets = @($FicheKeyDir) + $targets }
    foreach ($dir in $targets | Select-Object -Unique) {
        $n = 0
        try {
            New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
            foreach ($f in $src) {
                $dst = Join-Path $dir $f.Name
                if (Test-Path -LiteralPath $dst) { continue }
                $m = [regex]::Match($f.Name, $rx)
                $same = @(Get-ChildItem -LiteralPath $dir -Filter ('{0}-XPhare-{1}-*.txt' -f $m.Groups[1].Value, $m.Groups[2].Value) -File -ErrorAction SilentlyContinue)
                # Une fiche plus récente du même jour est déjà sur la clé : rien à copier.
                if (@($same | Where-Object { $_.Name -gt $f.Name }).Count) { continue }
                foreach ($o in $same) { Remove-Item -LiteralPath $o.FullName -Force -ErrorAction SilentlyContinue }
                Copy-Item -LiteralPath $f.FullName -Destination $dst -ErrorAction Stop
                $n++
            }
        }
        catch { Write-Log "  Fiches pour Mes cours non copiées sur la clé ($dir) : $($_.Exception.Message)" 'WARN' }
        if ($n) { Write-Log "Fiche(s) pour Mes cours restée(s) sur ce poste, copiée(s) sur la clé : $n · $dir" }
    }
}

function ConvertTo-HtmlText([string]$s) { [Net.WebUtility]::HtmlEncode($s) }

function New-SheetTable($Rows, [switch]$NoState) {
    $badge = @{ ok = 'OK'; warn = 'À VÉRIFIER'; err = 'ERREUR' }
    $lines = foreach ($r in $Rows) {
        $st = if ($NoState) { '' } else { "<td class='st'><span class='b $($r.State)'>$($badge[$r.State])</span></td>" }
        "<tr><td class='lbl'>$(ConvertTo-HtmlText $r.Label)</td><td>$(ConvertTo-HtmlText $r.Detail)</td>$st</tr>"
    }
    "<table>$($lines -join '')</table>"
}

# Bilan et conseils de la fiche, rédigés pour le client (les solutions du contrôle sont écrites pour le technicien).
# Chaque conseil : @{ Tone = ok / warn / err ; Title ; Text }.
function Get-ClientAdvice {
    $out = New-Object System.Collections.Generic.List[object]
    $add = { param($Tone, $Title, $Text) $out.Add([pscustomobject]@{ Tone = $Tone; Title = $Title; Text = $Text }) }
    $lr = $script:LastRun
    if ($lr -and @($lr.Items).Count) {
        $ok = @($lr.Items | Where-Object State -eq 'OK').Count
        $bad = @($lr.Items | Where-Object State -eq 'Erreur' | ForEach-Object Name)
        if ($bad.Count) {
            $what = if ($bad.Count -eq 1) { "1 opération n'a pas pu aboutir et sera reprise" } else { "$($bad.Count) opérations n'ont pas pu aboutir et seront reprises" }
            & $add 'err' 'Reste à faire' "$ok opération(s) réalisée(s) ; $what : $($bad -join ', ')."
        }
        else { & $add 'ok' 'Préparation terminée' "Les $ok opération(s) prévue(s) ont été réalisées." }
    }
    $advice = [ordered]@{
        'Batterie'             = 'warn', 'Batterie', 'La batterie a perdu une partie de sa capacité d''origine : l''autonomie est réduite. Un remplacement est à envisager.'
        'Disques'              = 'err', 'Disque', 'Le disque montre des signes de fatigue : sauvegardez vos documents sans attendre. Un remplacement est conseillé.'
        'Mémoire'              = 'warn', 'Mémoire', 'La quantité de mémoire limite la rapidité de l''ordinateur, surtout avec plusieurs logiciels ouverts. Une extension est conseillée.'
        'Version de Windows'   = 'err', 'Windows', 'Cette version de Windows ne reçoit plus (ou bientôt plus) de mises à jour de sécurité. Une mise à niveau est conseillée.'
        'Espace disque C:'     = 'warn', 'Espace disque', 'Le disque est presque plein : supprimez les fichiers inutiles (téléchargements, anciennes vidéos) pour garder un ordinateur rapide.'
        'Antivirus'            = 'err', 'Protection', 'L''ordinateur n''est pas correctement protégé contre les virus. À régulariser rapidement.'
        'BitLocker'            = 'warn', 'Chiffrement', 'Le disque n''est pas chiffré : en cas de perte ou de vol, vos données seraient lisibles.'
        'Redémarrage'          = 'warn', 'Redémarrage', 'Redémarrez l''ordinateur pour terminer l''installation des mises à jour.'
        'Activation de Windows' = 'err', 'Licence Windows', 'Windows n''est pas activé : certaines fonctions sont limitées. À régulariser.'
    }
    foreach ($c in @($script:LastChecks | Where-Object { $_ -and $_.State -ne 'ok' })) {
        if (-not $advice.Contains($c.Label)) { continue }
        $a = $advice[$c.Label]
        & $add $(if ($c.State -eq 'err') { 'err' } else { $a[0] }) $a[1] "$($a[2]) ($($c.Detail))"
    }
    $out
}

function Export-InterventionSheet {
    # Infos du poste lues à côté (WMI : 0,3 à 0,5 s) : la fenêtre reste réactive pendant l'écriture de la fiche.
    $info = try { Invoke-InBackground -Functions 'Get-PosteInfo', 'Get-BitLockerState' -Variables @{ IsAdmin = $IsAdmin } -Script { Get-PosteInfo } } catch { $null }
    if (-not $info -or $info -isnot [Collections.Specialized.OrderedDictionary]) { $info = Get-PosteInfo }
    $journal = @(Get-JournalEntries)
    $changes = Get-SnapshotChanges
    $now = Get-Date
    $parts = New-Object System.Collections.ArrayList
    $add = { param($s) [void]$parts.Add($s) }

    & $add "<h2>Poste</h2><div class='info'>"
    foreach ($k in $info.Keys | Where-Object { $_ -ne 'Compte' }) { & $add "<div><span>$(ConvertTo-HtmlText $k)</span>$(ConvertTo-HtmlText "$(if ($info[$k]) { $info[$k] } else { '—' })")</div>" }
    & $add '</div>'

    & $add '<h2>Travaux réalisés</h2>'
    if ($journal.Count) {
        # Durée de la préparation : périodes où au moins un élément tournait, mises bout à bout (les attentes entre
        # deux paniers, les redémarrages et la nuit ne comptent pas). Éléments simultanés comptés une seule fois.
        $spans = @(@(foreach ($j in $journal) { if ($j.Debut -and $j.Date) { try { [pscustomobject]@{ S = [datetime]$j.Debut; E = [datetime]$j.Date } } catch {} } }) | Sort-Object S)
        $busy = 0; $cumul = 0; $curS = $null; $curE = $null
        foreach ($sp in $spans) {
            $cumul += ($sp.E - $sp.S).TotalSeconds
            if ($curE -and $sp.S -le $curE) { if ($sp.E -gt $curE) { $curE = $sp.E } }
            else { if ($curE) { $busy += ($curE - $curS).TotalSeconds }; $curS = $sp.S; $curE = $sp.E }
        }
        if ($curE) { $busy += ($curE - $curS).TotalSeconds }
        if ($spans.Count) {
            $from = $spans[0].S; $to = ($spans | Sort-Object E -Descending | Select-Object -First 1).E
            & $add ("<p class='dur'><b>Durée de la préparation : {0}</b> · du {1:dd/MM à HH:mm} au {2:dd/MM à HH:mm} · {3} élément(s) chronométré(s){4}</p>" -f
                (Format-Duration $busy), $from, $to, $spans.Count, $(if ($cumul -gt $busy + 60) { " · $(Format-Duration $cumul) de travail cumulé (éléments menés en parallèle)" } else { '' }))
        }
        $rows = foreach ($j in $journal) {
            $d = try { '{0:dd/MM HH:mm}' -f [datetime]$j.Date } catch { $j.Date }
            $len = if ("$($j.Secondes)" -match '^\d+$') { "<small>$(Format-Duration ([double]$j.Secondes))</small>" } else { '' }
            $st = if ($j.Etat -eq 'Erreur') { "<span class='b err'>ERREUR</span>" } else { "<span class='b ok'>OK</span>" }
            "<tr><td class='d'>$d$len</td><td class='lbl'>$(ConvertTo-HtmlText $j.Element)<small>$(ConvertTo-HtmlText $j.Type)</small></td><td>$(ConvertTo-HtmlText $j.Resultat)</td><td class='st'>$st</td></tr>"
        }
        & $add "<table>$($rows -join '')</table>"
    }
    else { & $add "<p class='empty'>Aucune action enregistrée par l'outil depuis le premier lancement du panier.</p>" }

    $tips = @(Get-ClientAdvice)
    if ($tips.Count) {
        & $add '<h2>Bilan et conseils</h2><div class="advice">'
        foreach ($t in $tips) { & $add "<div class='a $($t.Tone)'><b>$(ConvertTo-HtmlText $t.Title)</b>$(ConvertTo-HtmlText $t.Text)</div>" }
        & $add '</div>'
    }

    if ($changes) {
        & $add ("<h2>Logiciels · changements depuis le {0:dd/MM/yyyy à HH:mm}</h2>" -f $changes.Date)
        & $add (New-SheetTable @($changes.Rows | Where-Object Detail -ne 'aucun') -NoState)
        if (-not @($changes.Rows | Where-Object Detail -ne 'aucun').Count) { & $add "<p class='empty'>Aucun logiciel ajouté, retiré ou mis à jour.</p>" }
    }

    if (@($script:LastAlerts).Count) {
        & $add "<h2>Alertes · $(@($script:LastAlerts).Count)</h2>"
        & $add (New-SheetTable $script:LastAlerts)
    }

    if ($script:LastChecks) {
        $warn = @($script:LastChecks | Where-Object State -ne 'ok').Count
        $score = Get-HealthScore (@($script:LastChecks) + @($script:LastAlerts))
        $tone = if ($score -ge 85) { 'ok' } elseif ($score -ge 60) { 'warn' } else { 'err' }
        & $add "<h2>$CheckLabel · $(if ($warn) { "$warn point(s) à vérifier" } else { 'tout est en ordre' }) <span class='b $tone'>SANTÉ $score / 100</span></h2>"
        & $add (New-SheetTable $script:LastChecks)
    }

    # Avant / après : points dont l'état a changé entre la première analyse de la session et la dernière.
    $names = @{ ok = 'OK'; warn = 'À VÉRIFIER'; err = 'ERREUR' }
    $rank = @{ ok = 0; warn = 1; err = 2 }
    $delta = foreach ($k in @($script:DiagResults.Keys)) {
        if (-not $script:DiagFirst.ContainsKey($k)) { continue }
        $f = $script:DiagFirst[$k]
        foreach ($r in $script:DiagResults[$k].Rows) {
            if (-not $f.States.ContainsKey($r.Label) -or $f.States[$r.Label] -eq $r.State) { continue }
            [pscustomobject]@{ Theme = $script:DiagResults[$k].Label; Label = $r.Label; Before = $f.States[$r.Label]; After = $r.State; Better = $rank[$r.State] -lt $rank[$f.States[$r.Label]] }
        }
    }
    $delta = @($delta)
    if ($delta.Count) {
        $better = @($delta | Where-Object Better).Count
        & $add ("<h2>Avant / après l'intervention · {0} point(s) amélioré(s){1}</h2>" -f $better, $(if ($delta.Count - $better) { ", $($delta.Count - $better) dégradé(s)" }))
        $trs = foreach ($x in $delta | Sort-Object { -not $_.Better }, Theme) {
            "<tr><td class='lbl'>$(ConvertTo-HtmlText $x.Label)<small>$(ConvertTo-HtmlText $x.Theme)</small></td><td class='st'><span class='b $($x.Before)'>$($names[$x.Before])</span></td><td class='st'>→</td><td class='st'><span class='b $($x.After)'>$($names[$x.After])</span></td></tr>"
        }
        & $add "<table>$($trs -join '')</table>"
    }

    foreach ($k in @($script:DiagResults.Keys)) {
        $d = $script:DiagResults[$k]
        & $add ("<h2>Diagnostic · {0} <small>({1:dd/MM HH:mm})</small></h2>" -f (ConvertTo-HtmlText $d.Label), $d.Time)
        & $add (New-SheetTable $d.Rows)
    }

    $pc = ConvertTo-HtmlText $env:COMPUTERNAME
    $html = @"
<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>Fiche d'intervention · $pc</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;color:#1d1d22;background:#ececef;margin:0}
.page{max-width:900px;margin:24px auto;background:#fff;padding:36px 44px;box-shadow:0 2px 14px rgba(0,0,0,.1)}
header{display:flex;justify-content:space-between;align-items:flex-end;border-bottom:3px solid #0067C0;padding-bottom:14px}
.brand{font-family:Consolas,monospace;font-weight:bold;font-size:15px}.brand i{color:#0067C0;font-style:normal;font-size:11px;margin-left:6px}
h1{font-size:26px;margin:8px 0 0}
.meta{text-align:right;font-size:13px;color:#555;line-height:1.5}
.fields{display:grid;grid-template-columns:repeat(3,1fr);gap:14px;margin:18px 0 4px}
.f label,.info span{display:block;font-size:10px;letter-spacing:.08em;color:#888;text-transform:uppercase}
.f div{border-bottom:1px solid #bbb;min-height:22px;padding:2px 0;outline:none}
h2{font-size:12px;letter-spacing:.1em;text-transform:uppercase;color:#0067C0;margin:26px 0 8px;font-family:Consolas,monospace}
h2 small{color:#999;letter-spacing:0;text-transform:none}
table{width:100%;border-collapse:collapse;font-size:12.5px}
td{padding:6px 8px;border-bottom:1px solid #eee;vertical-align:top}
td.lbl{font-weight:600;width:210px}td.lbl small{display:block;font-weight:normal;color:#999;font-size:10.5px}
td.st{width:86px;text-align:right}td.d{width:78px;color:#777;white-space:nowrap}td.d small{display:block;color:#aaa;font-size:10.5px}
.dur{font-size:13px;margin:0 0 10px;color:#444}.dur b{color:#1d1d22}
.b{font-family:Consolas,monospace;font-size:10px;font-weight:bold;padding:2px 7px;border-radius:9px;white-space:nowrap}
.b.ok{background:#e3f5e8;color:#1f7a37}.b.warn{background:#fdf1d6;color:#8a6100}.b.err{background:#fde3e1;color:#b3140b}
.info{display:grid;grid-template-columns:1fr 1fr;gap:8px 28px;font-size:12.5px}
.obs{border:1px solid #bbb;min-height:80px;padding:8px;border-radius:4px;outline:none;font-size:13px}
.sign{display:grid;grid-template-columns:1fr 1fr;gap:24px;margin-top:22px}
.sign div{border:1px solid #bbb;height:90px;border-radius:4px;padding:6px 8px;font-size:10px;color:#888;text-transform:uppercase;letter-spacing:.08em}
.empty{color:#888;font-style:italic;font-size:12.5px}
.advice{display:grid;gap:8px}.advice .a{border-left:4px solid #ccc;background:#f7f7f9;padding:8px 12px;font-size:12.5px;line-height:1.45;border-radius:0 4px 4px 0}
.advice .a b{display:block;font-size:12px;margin-bottom:2px}.advice .ok{border-color:#1f7a37}.advice .warn{border-color:#c98a00}.advice .err{border-color:#b3140b}
.tools{max-width:900px;margin:18px auto 0;display:flex;justify-content:flex-end;align-items:center;gap:14px;font-size:12px;color:#666}
button{background:#0067C0;color:#fff;border:0;padding:9px 18px;font-weight:bold;border-radius:4px;cursor:pointer}
footer{margin-top:24px;font-size:10.5px;color:#999;text-align:center}
@media print{body{background:#fff}.page{box-shadow:none;margin:0;padding:0;max-width:none}.tools{display:none}tr{page-break-inside:avoid}h2{page-break-after:avoid}.f div,.obs{border-color:#999}}
</style></head>
<body>
<div class="tools">Compléter les champs dans la page avant d'imprimer (ils ne sont pas enregistrés).<button onclick="window.print()">IMPRIMER / PDF</button></div>
<div class="page">
<header><div><div class="brand">XPhare<i>&#9632;</i></div><h1>Fiche d'intervention</h1></div>
<div class="meta">$($now.ToString('dddd d MMMM yyyy', [Globalization.CultureInfo]'fr-FR'))<br>$pc · $(ConvertTo-HtmlText $info['N° série'])</div></header>
<div class="fields"><div class="f"><label>Client</label><div contenteditable="true"></div></div><div class="f"><label>Intervenant</label><div contenteditable="true"></div></div><div class="f"><label>N° de ticket</label><div contenteditable="true"></div></div></div>
$($parts -join "`n")
<h2>Observations</h2><div class="obs" contenteditable="true"></div>
<div class="sign"><div>Signature du technicien</div><div>Signature du client</div></div>
<footer>Fiche générée le $($now.ToString('dd/MM/yyyy à HH:mm')) par XPhare (version $ToolVersion)</footer>
</div></body></html>
"@
    New-Item -ItemType Directory -Path $SheetDir -Force -ErrorAction SilentlyContinue | Out-Null
    $file = Join-Path $SheetDir ('Fiche_{0}_{1:yyyyMMdd_HHmm}.html' -f $env:COMPUTERNAME, $now)
    [IO.File]::WriteAllText($file, (ConvertTo-BrandHtml $html), (New-Object Text.UTF8Encoding $true))
    Write-Log "Fiche d'intervention : $file ($($journal.Count) action(s) du journal)."
    $script:MesCoursFiles = @()
    try { $script:MesCoursFiles = @(Export-MesCoursSheet $info $journal $changes $busy (Split-Path -Leaf $file) $now) }
    catch { Write-Log "Fiche pour Mes cours non créée : $($_.Exception.Message)" 'WARN' }
    $file
}

# Message de fin d'écriture : dit où est vraiment la fiche (clé branchée ou non, écriture refusée).
function Get-FicheToast([string[]]$Files, [string[]]$KeyDirs) {
    if (-not $Files.Count) { return @{ Text = 'Fiche pour Mes cours non créée (voir le journal)'; Kind = 'err' } }
    $onKey = @($Files | Where-Object { $d = Split-Path -Parent $_; $KeyDirs -contains $d }).Count
    if ($onKey) { return @{ Text = 'Fiche pour Mes cours enregistrée (dossier Fiches de la clé)'; Kind = 'ok' } }
    @{ Text = 'Fiche pour Mes cours gardée sur ce poste (pas écrite sur une clé)'; Kind = 'warn' }
}

# Fiche pour le logiciel « Mes cours » (rapports d'intervention) : un fichier texte qu'il importe comme un inventaire
# (Interventions › Plus… › Importer un inventaire…, ou glissé sur l'intervention). En-tête reconnaissable, lignes
# « Clé : valeur » du poste (champs de l'intervention, historique du poste), puis des sections : travaux, logiciels,
# alertes, contrôle, diagnostic, une ligne par élément, champs séparés par « | ». Écrite à côté de la fiche HTML, et
# dans le dossier Fiches de l'outil (la clé USB) pour la rapporter sans rien chercher.
function Export-MesCoursSheet($Info, $Journal, $Changes, $Busy, [string]$HtmlName, [datetime]$Now) {
    # Une ligne : sans retour à la ligne ; « | » interdit sauf dans le dernier champ.
    $one = { param($s) (("$s" -replace '[\r\n\t]+', ' ') -replace '\s{2,}', ' ').Trim() }
    $cell = { param($s) (& $one $s) -replace '\|', '/' }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# Fiche d'intervention XPhare (format 1) - à importer dans Mes cours : Interventions › Importer un inventaire…, ou glisser ce fichier sur l'intervention")
    $map = [ordered]@{ 'PC' = 'Nom du poste'; 'N° série' = 'Numéro de série'; 'Modèle' = 'Modèle'; 'Windows' = 'Windows'; 'RAM' = 'Mémoire (Go)'
                       'Disque C:' = 'Disque C'; 'IP' = 'Adresse IP'; 'Domaine' = 'Domaine'; 'Compte' = 'Utilisateur connecté'; 'BitLocker' = 'BitLocker' }
    foreach ($k in $map.Keys) {
        $v = "$($Info[$k])"
        if ($k -eq 'RAM') { $v = $v -replace '\s*Go$', '' }
        if ($v) { $lines.Add("$($map[$k]) : $(& $one $v)") }
    }
    $lines.Add("Date du relevé : {0:yyyy-MM-dd HH:mm:ss}" -f $Now)
    $lines.Add(''); $lines.Add('[XPhare]')
    $lines.Add("Fiche : $HtmlName")
    if ($script:LastChecks) { $lines.Add("Santé : $(Get-HealthScore (@($script:LastChecks) + @($script:LastAlerts))) / 100") }
    if ($Busy) { $lines.Add("Durée : $([int]$Busy)") }
    $timed = @($Journal | Where-Object { $_.Debut })
    if ($timed.Count) {
        $lines.Add("Début : $(($timed | Sort-Object Debut | Select-Object -First 1).Debut)")
        $lines.Add("Fin : $(($Journal | Sort-Object Date -Descending | Select-Object -First 1).Date)")
    }
    if ($Journal.Count) {
        $lines.Add(''); $lines.Add('[Travaux]')
        foreach ($j in $Journal) { $lines.Add(('{0} | {1} | {2} | {3} | {4} | {5}' -f (& $cell $j.Date), (& $cell $j.Secondes), (& $cell $j.Etat), (& $cell $j.Type), (& $cell $j.Element), (& $one $j.Resultat))) }
    }
    $soft = @($Changes.Rows | Where-Object { $_ -and $_.Detail -ne 'aucun' })
    if ($soft.Count) {
        $lines.Add(''); $lines.Add('[Logiciels]')
        foreach ($r in $soft) { $lines.Add("$(& $cell $r.Label) | $(& $one $r.Detail)") }
    }
    # Bilan et conseils (les mêmes que la fiche client) : « ton | titre | texte ». Section ignorée par les versions de
    # Mes cours qui ne la connaissent pas.
    $tips = @(Get-ClientAdvice)
    if ($tips.Count) {
        $lines.Add(''); $lines.Add('[Bilan]')
        foreach ($t in $tips) { $lines.Add("$(& $cell $t.Tone) | $(& $cell $t.Title) | $(& $one $t.Text)") }
    }
    foreach ($sec in @(@('Alertes', @($script:LastAlerts)), @('Contrôle', @($script:LastChecks)))) {
        $rows = @($sec[1] | Where-Object { $_ })
        if (-not $rows.Count) { continue }
        $lines.Add(''); $lines.Add("[$($sec[0])]")
        foreach ($r in $rows) { $lines.Add("$(& $cell $r.State) | $(& $cell $r.Label) | $(& $one $r.Detail)") }
    }
    foreach ($k in @($script:DiagResults.Keys)) {
        $d = $script:DiagResults[$k]
        $lines.Add(''); $lines.Add(('[Diagnostic | {0} | {1:yyyy-MM-ddTHH:mm:ss}]' -f ((& $cell $d.Label) -replace '[\[\]]', ''), $d.Time))
        foreach ($r in @($d.Rows)) { $lines.Add("$(& $cell $r.State) | $(& $cell $r.Label) | $(& $one $r.Detail)") }
    }
    $name = '{0}-XPhare-{1:yyyyMMdd-HHmm}.txt' -f $env:COMPUTERNAME, $Now
    $written = @()
    $keyDirs = @(Get-KeyFicheDirs)
    foreach ($dir in @(@($SheetDir, $FicheKeyDir) + $keyDirs) | Where-Object { $_ } | Select-Object -Unique) {
        try {
            New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
            # Fiches du même poste écrites plus tôt dans la journée : remplacées (le journal est cumulé, la dernière
            # fiche contient tout). Mes cours ne propose ainsi qu'une fiche par poste et par jour.
            # Nouvelle fiche écrite d'abord : si l'écriture échoue (clé pleine ou retirée), l'ancienne reste.
            $f = Join-Path $dir $name
            [IO.File]::WriteAllText($f, ($lines -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding $true))
            foreach ($old in Get-ChildItem -LiteralPath $dir -Filter ('{0}-XPhare-{1:yyyyMMdd}-*.txt' -f $env:COMPUTERNAME, $Now) -File -ErrorAction SilentlyContinue) {
                if ($old.Name -ne $name) { Remove-Item -LiteralPath $old.FullName -Force -ErrorAction SilentlyContinue }
            }
            $written += $f
        }
        catch { Write-Log "  Fiche pour Mes cours non écrite dans $dir : $($_.Exception.Message)" 'WARN' }
    }
    if ($written.Count) { Write-Log "Fiche pour Mes cours : $($written -join ' · ')" }
    # Outil lancé ailleurs que d'une clé (disque de Windows, partage) et aucune clé de l'outil branchée : la fiche
    # attend sur ce poste.
    if (-not $keyDirs.Count -and -not (Test-ToolOnKey)) {
        Write-Log "  Aucune clé de l'outil branchée : fiche pour Mes cours gardée sur ce poste ($SheetDir). Elle sera copiée sur la clé au prochain lancement de l'outil sur ce poste, clé branchée." 'WARN'
    }
    $written
}

function Open-InterventionSheet {
    try { $f = Export-InterventionSheet; Start-Process $f; Show-Toast "Fiche enregistrée : $(Split-Path -Leaf $f)" }
    catch { Write-Log "Fiche d'intervention non créée : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Fiche d''intervention non créée (voir le journal)' 'err' }
}
#endregion

