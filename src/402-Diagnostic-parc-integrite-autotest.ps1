# --- Parc de postes : diagnostics exportés (JSON) d'un dossier, le plus récent par poste comparé au précédent.
$ParcDropAlert = 5   # baisse de santé (points) à partir de laquelle un poste est signalé « en baisse »
function Get-ParcDocScore($Doc) {
    if ($null -ne $Doc.Score) { return [int]$Doc.Score }
    Get-HealthScore @($Doc.Themes | ForEach-Object { $_.Points | ForEach-Object { [pscustomobject]@{ Label = $_.Libelle; State = $_.Etat } } })
}
# Solution la plus précise vue pour un problème du parc : correction, écrite, réparation automatique du thème,
# conseil, action manuelle (ou « secours » dans les anciens exports).
function Get-ParcSolutionKind($Kinds, [bool]$Fixable) {
    if ($Fixable) { return 'correction' }
    foreach ($k in 'texte', 'auto', 'connaissance', 'manuel', 'secours') { if ($Kinds -and $Kinds.ContainsKey($k)) { return $k } }
    'inconnue'
}
function Measure-Parc($Docs) {
    $byPc = @{}
    foreach ($d in $Docs) {
        if (-not $d.Poste -or -not $d.Date) { continue }
        if (-not $byPc.ContainsKey($d.Poste)) { $byPc[$d.Poste] = New-Object System.Collections.ArrayList }
        [void]$byPc[$d.Poste].Add($d)
    }
    $freq = @{}
    $postes = foreach ($pc in $byPc.Keys) {
        $hist = @($byPc[$pc] | Sort-Object { "$($_.Date)" })
        $d = $hist[-1]
        $prev = if ($hist.Count -gt 1) { Get-ParcDocScore $hist[-2] } else { $null }
        $pts = @($d.Themes | ForEach-Object { $theme = $_.Libelle; $_.Points | ForEach-Object { [pscustomobject]@{ Theme = $theme; Label = $_.Libelle; State = $_.Etat; Fix = $_.Correction; Kind = $_.Solution } } })
        $bad = @($pts | Where-Object State -ne 'ok')
        foreach ($b in $bad) {
            $k = "$($b.Theme) · $($b.Label)"
            if (-not $freq.ContainsKey($k)) { $freq[$k] = @{ Pcs = @{}; Fix = $false; Kinds = @{} } }
            $freq[$k].Pcs[$pc] = 1
            if ($b.Fix) { $freq[$k].Fix = $true }
            if ($b.Kind) { $freq[$k].Kinds["$($b.Kind)"] = 1 }
        }
        $score = Get-ParcDocScore $d
        [pscustomobject]@{ Poste = $pc; Date = "$($d.Date)"; Model = "$($d.Modele)"; Client = "$($d.Client)"
                           Score = $score; Previous = $prev; Delta = $(if ($null -ne $prev) { $score - $prev } else { $null })
                           Err = @($bad | Where-Object State -eq 'err').Count; Warn = @($bad | Where-Object State -eq 'warn').Count
                           Top = @($bad | Sort-Object @{ Expression = { if ($_.State -eq 'err') { 0 } else { 1 } } } | Select-Object -First 3 | ForEach-Object { "$($_.Theme) · $($_.Label)" }) }
    }
    $postes = @($postes | Sort-Object Score, Poste)
    $clients = @($postes | Group-Object { if ($_.Client) { $_.Client } else { '(sans domaine)' } } | ForEach-Object {
        [pscustomobject]@{ Client = $_.Name; Count = $_.Count; Average = [int][math]::Round(($_.Group | Measure-Object Score -Average).Average)
                           Lowest = ($_.Group | Sort-Object Score | Select-Object -First 1).Poste } } | Sort-Object Average, Client)
    @{ Postes = $postes
       Falling = @($postes | Where-Object { $null -ne $_.Delta -and $_.Delta -le -$ParcDropAlert } | Sort-Object Delta)
       Clients = $clients
       Frequent = @($freq.Keys | ForEach-Object { [pscustomobject]@{ Label = $_; Count = $freq[$_].Pcs.Count; Fixable = $freq[$_].Fix; Solution = Get-ParcSolutionKind $freq[$_].Kinds $freq[$_].Fix } } | Sort-Object Count -Descending | Select-Object -First 15)
       # À traiter en priorité : problèmes fréquents sans correction en un clic, les moins bien couverts d'abord.
       Priority = @($freq.Keys | Where-Object { -not $freq[$_].Fix } | ForEach-Object { [pscustomobject]@{ Label = $_; Count = $freq[$_].Pcs.Count; Solution = Get-ParcSolutionKind $freq[$_].Kinds $false } } |
                    Sort-Object @{ Expression = { @{ secours = 0; manuel = 0; connaissance = 1; auto = 2; texte = 3 }["$($_.Solution)"] } }, @{ Expression = 'Count'; Descending = $true } | Select-Object -First 10) }
}

function Export-ParcReport([string]$Folder) {
    $docs = @(Get-ChildItem -LiteralPath $Folder -Filter 'Diagnostic_*.json' -File -ErrorAction Stop | ForEach-Object {
        try { Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-Log "Parc : $($_.Name) illisible, ignoré" 'WARN' } })
    if (-not $docs.Count) { Show-Toast 'Aucun diagnostic exporté (Diagnostic_*.json) dans ce dossier' 'warn'; return }
    $m = Measure-Parc $docs
    $h = { param($s) ConvertTo-HtmlText "$s" }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Parc de postes</title><style>
body{font-family:Segoe UI,Arial,sans-serif;color:#1d1d22;margin:32px auto;max-width:1100px;padding:0 20px} h1{font-size:26px;margin:4px 0}
h2{font-size:15px;text-transform:uppercase;letter-spacing:.06em;color:#0067C0;margin:26px 0 8px;border-bottom:2px solid #0067C0;padding-bottom:4px}
.brand{font-weight:700;font-size:13px;letter-spacing:.1em;color:#0067C0} .meta{color:#666;font-size:13px}
table{border-collapse:collapse;width:100%;font-size:13px} td,th{border-bottom:1px solid #eee;padding:6px 8px;text-align:left;vertical-align:top} th{background:#f6f6f8}
.s{font-weight:700} .g{color:#1f7a35} .o{color:#8a5d00} .r{color:#b3261e}
</style></head><body><div class="brand">$(& $h $Brand.Name.ToUpper())</div><h1>Parc de postes</h1>
<div class="meta">$($m.Postes.Count) poste(s) · dernier diagnostic exporté de chacun · dossier $(& $h $Folder) · $('{0:dd/MM/yyyy HH:mm}' -f (Get-Date))</div>
"@)
    $evo = { param($x) if ($null -eq $x.Delta) { '—' } elseif ($x.Delta -gt 0) { "<span class='g'>+$($x.Delta)</span>" } elseif ($x.Delta -lt 0) { "<span class='r'>$($x.Delta)</span>" } else { '=' } }
    if ($m.Falling.Count) {
        [void]$sb.Append("<h2>Santé en baisse depuis le diagnostic précédent (−$ParcDropAlert ou plus)</h2><table><tr><th>Poste</th><th>Client</th><th>Avant</th><th>Maintenant</th><th>Évolution</th><th>Principaux problèmes</th></tr>")
        foreach ($x in $m.Falling) { [void]$sb.Append("<tr><td>$(& $h $x.Poste)</td><td>$(& $h $x.Client)</td><td>$($x.Previous)</td><td class=`"s r`">$($x.Score)</td><td>$(& $evo $x)</td><td>$(& $h ($x.Top -join ' ; '))</td></tr>") }
        [void]$sb.Append('</table>')
    }
    if ($m.Clients.Count -gt 1) {
        [void]$sb.Append('<h2>Par client (domaine)</h2><table><tr><th>Client</th><th>Postes</th><th>Santé moyenne</th><th>Poste le plus fragile</th></tr>')
        foreach ($c in $m.Clients) { $cls = if ($c.Average -ge 85) { 'g' } elseif ($c.Average -ge 60) { 'o' } else { 'r' }; [void]$sb.Append("<tr><td>$(& $h $c.Client)</td><td>$($c.Count)</td><td class=`"s $cls`">$($c.Average)</td><td>$(& $h $c.Lowest)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append('<h2>Postes, du plus fragile au plus sain</h2><table><tr><th>Poste</th><th>Client</th><th>Modèle</th><th>Diagnostic du</th><th>Santé</th><th>Évolution</th><th>Erreurs</th><th>À vérifier</th><th>Principaux problèmes</th></tr>')
    foreach ($x in $m.Postes) {
        $cls = if ($x.Score -ge 85) { 'g' } elseif ($x.Score -ge 60) { 'o' } else { 'r' }
        $when = try { '{0:dd/MM/yyyy}' -f [datetime]$x.Date } catch { & $h $x.Date }
        [void]$sb.Append("<tr><td>$(& $h $x.Poste)</td><td>$(& $h $x.Client)</td><td>$(& $h $x.Model)</td><td>$when</td><td class=`"s $cls`">$($x.Score)</td><td>$(& $evo $x)</td><td>$($x.Err)</td><td>$($x.Warn)</td><td>$(& $h ($x.Top -join ' ; '))</td></tr>")
    }
    $kindText = @{ correction = 'correction en un clic'; texte = 'solution écrite'; connaissance = 'conseil général'; auto = 'réparation automatique du thème (générale)'; manuel = 'action manuelle'; secours = 'aucune précise (ancien export)'; inconnue = 'non renseignée (ancien export)' }
    [void]$sb.Append('</table><h2>Problèmes les plus fréquents</h2><table><tr><th>Point</th><th>Postes touchés</th><th>Solution dans l''outil</th></tr>')
    foreach ($f in $m.Frequent) { [void]$sb.Append("<tr><td>$(& $h $f.Label)</td><td>$($f.Count)</td><td>$(& $h $kindText["$($f.Solution)"])</td></tr>") }
    if ($m.Priority.Count) {
        [void]$sb.Append('</table><h2>À améliorer en priorité dans l''outil</h2><p class="meta">Problèmes fréquents sans correction en un clic : ajouter une correction, un guide ou une ligne Contrôle au catalogue.</p><table><tr><th>Point</th><th>Postes touchés</th><th>Solution aujourd''hui</th></tr>')
        foreach ($f in $m.Priority) { [void]$sb.Append("<tr><td>$(& $h $f.Label)</td><td>$($f.Count)</td><td>$(& $h $kindText["$($f.Solution)"])</td></tr>") }
    }
    [void]$sb.Append("</table><p class=`"meta`">Établi avec XPhare $ToolVersion à partir des fichiers Diagnostic_*.json.</p></body></html>")
    $file = Join-Path $LogDir ('Parc_{0:yyyyMMdd_HHmm}.html' -f (Get-Date))
    [IO.File]::WriteAllText($file, (ConvertTo-BrandHtml $sb.ToString()), (New-Object Text.UTF8Encoding $true))
    Write-Log "Parc de postes : $($m.Postes.Count) poste(s) · $file"
    if (-not $script:TroubleQuiet -and -not $SelfTest) { Start-Process $file }
    $file
}

function Show-ParcReport {
    $default = if ($SolutionShare -and (Test-Path -LiteralPath (Join-Path $SolutionShare 'Diagnostics'))) { Join-Path $SolutionShare 'Diagnostics' } else { $LogDir }
    $folder = "$(Show-XInput 'Dossier où sont rassemblés les diagnostics exportés (fichiers Diagnostic_*.json de chaque poste) :' 'XPhare · Parc de postes' $default)".Trim().Trim('"')
    if (-not $folder) { return }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { Show-Toast "Dossier introuvable : $folder" 'warn'; return }
    try { [void](Export-ParcReport $folder) } catch { Write-Log "Parc de postes impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Parc impossible (voir le journal)' 'err' }
}

# --- Intégrité de l'outil : empreintes de XPhare.ps1 et des catalogues validées par un administrateur, gardées dans le
# dossier XPhare-Admin (un compte standard ne peut pas les réécrire). Fichier modifié depuis : signalé au lancement.
$IntegrityFile = Join-Path $AdminDir 'Integrite.json'
function Get-IntegrityTargets {
    @(@($PSCommandPath, $CatalogFile) + @(Get-ClientCatalogFiles (Split-Path -LiteralPath $CatalogFile) (Get-CatalogContext)) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Sort-Object -Unique)
}
function Compare-Integrity($Saved, $Current) {
    @(foreach ($k in $Current.Keys) { if (-not $Saved.ContainsKey($k) -or $Saved[$k] -ne $Current[$k]) { $k } })
}
function Get-IntegrityState {
    if (-not (Test-Path -LiteralPath $IntegrityFile)) { return @{ State = 'absent' } }
    if (-not (Test-TrustedFile $IntegrityFile)) { return @{ State = 'suspect' } }
    $j = try { Get-Content -LiteralPath $IntegrityFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
    if (-not $j) { return @{ State = 'suspect' } }
    $saved = @{}; foreach ($f in @($j.Files)) { $saved["$($f.Path)".ToLowerInvariant()] = "$($f.Hash)" }
    $now = @{}; foreach ($t in Get-IntegrityTargets) { $now[$t.ToLowerInvariant()] = (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash }
    $changed = @(Compare-Integrity $saved $now)
    @{ State = $(if ($changed.Count) { 'changed' } else { 'ok' }); Changed = $changed; Date = "$($j.Date)" }
}
function Test-ToolIntegrity {
    $s = try { Get-IntegrityState } catch { @{ State = 'erreur'; Error = $_.Exception.Message } }
    switch ($s.State) {
        'absent'  { Write-Log 'Version de l''outil non validée sur ce poste (Apparence > « Valider cette version de l''outil »).' }
        'ok'      { Write-Log "Intégrité : outil et catalogue identiques à la version validée$(if ($s.Date) { " le $($s.Date)" })." }
        'changed' { Write-Log "Intégrité : modifié depuis la validation : $(($s.Changed | ForEach-Object { Split-Path -Leaf $_ }) -join ', ')" 'WARN'; Show-Toast 'Outil ou catalogue modifié depuis sa validation : vérifier (journal)' 'warn' }
        'suspect' { Write-Log "Intégrité : fichier des empreintes non sûr ($IntegrityFile) : ignoré." 'WARN' }
        default   { Write-Log "Intégrité non vérifiée : $($s.Error)" 'WARN' }
    }
    $s
}
function Approve-ToolIntegrity {
    if ((Show-XMessage "Enregistrer les empreintes de cette version de l'outil et du catalogue ?`n`n$((Get-IntegrityTargets) -join "`n")`n`nToute modification ultérieure sera signalée au lancement." 'XPhare · Valider cette version' 'YesNo' 'Question') -ne 'Yes') { return }
    $lit = '@(' + ((Get-IntegrityTargets | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', ') + ')'
    $body = @"
$AdminDirScript
`$files = @(foreach (`$p in $lit) { [pscustomobject]@{ Path = `$p; Hash = (Get-FileHash -LiteralPath `$p -Algorithm SHA256).Hash } })
[pscustomobject]@{ Date = (Get-Date).ToString('s'); Par = `$env:USERNAME; Files = `$files } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $(ConvertTo-PsLiteral $IntegrityFile) -Encoding UTF8
"@
    Invoke-QueuedAction 'Valider cette version de l''outil' {
        param($body)
        if ((Invoke-Elevated $body -Plan 'Empreintes') -ne 0) { throw "validation impossible$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
        Write-Log 'Intégrité : version de l''outil et catalogue validés.'
        'version validée : toute modification sera signalée'
    } $body
}

# --- Raccourcis clavier : Ctrl+F recherche, F5 relance, Ctrl+Z annule la dernière correction (diagnostic).
function Enter-SearchShortcut {
    if ($script:View -eq 'Diag' -or $script:View -in 'Check', 'Help') {
        if ($script:View -ne 'Diag') { Select-Node $script:DiagNode }
        if ($script:DiagSearchInput) { $script:DiagSearchInput.Focus() | Out-Null; $script:DiagSearchInput.SelectAll() }
    }
    else { $SearchBox.Focus() | Out-Null; $SearchBox.SelectAll() }
}
function Invoke-RefreshShortcut {
    switch ($script:View) {
        'Diag'  { if ($script:DiagLastTheme -and $DiagThemes.Contains($script:DiagLastTheme)) { Invoke-DiagTheme $script:DiagLastTheme } else { Show-Toast 'Aucune analyse à relancer' 'info' } }
        'Check' { Show-Check }
        default { if ($BtnRefresh.IsEnabled) { $BtnRefresh.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } }
    }
}

# --- Test automatique de l'interface (-Test) : chaque vue et les fonctions du diagnostic, fenêtre hors de l'écran, sans
# rien corriger. Résultat dans C:\Temp\XPhare\Logs\AutoTest_*.txt et code de sortie (0 = tout est passé).
# Image de la fenêtre rendue par WPF (fonctionne fenêtre hors de l'écran) : contrôle visuel du test automatique.
# Images pour la documentation (XPHARE_ANONYME=1) : nom du poste, compte, adresses IP et dossiers du technicien
# remplacés à l'écran par des valeurs fictives avant l'image. Rien n'est changé sur le poste.
function Get-AnonymousReplacements {
    $map = [ordered]@{}
    $map[[regex]::Escape($RootPath)] = 'E:\Utilitaires'
    if ($env:USERPROFILE) { $map[[regex]::Escape($env:USERPROFILE)] = 'C:\Users\jdupont' }
    $map['\b' + [regex]::Escape($env:COMPUTERNAME) + '\b'] = 'PC-COMPTA-01'
    if ($env:USERDOMAIN -and $env:USERDOMAIN -ne $env:COMPUTERNAME) { $map['\b' + [regex]::Escape($env:USERDOMAIN) + '\b'] = 'CABINET' }
    $map['\b' + [regex]::Escape($env:USERNAME) + '\b'] = 'jdupont'
    $map['\b(?!127\.)(?:\d{1,3}\.){3}\d{1,3}\b'] = '192.168.1.25'
    $map['\b(?:[0-9A-F]{2}[:-]){5}[0-9A-F]{2}\b'] = '00-11-22-33-44-55'
    $map
}
function ConvertTo-AnonymousText([string]$Text, $Map) {
    foreach ($k in $Map.Keys) { $Text = [regex]::Replace($Text, $k, $Map[$k], 'IgnoreCase') }
    $Text
}
function Hide-PersonalText($Node, $Map) {
    if ($Node -is [Windows.Documents.Run]) { $Node.Text = ConvertTo-AnonymousText $Node.Text $Map; return }
    if ($Node -is [Windows.Documents.Span] -or $Node -is [Windows.Documents.Paragraph]) { foreach ($i in @($Node.Inlines)) { Hide-PersonalText $i $Map }; return }
    if ($Node -is [Windows.Controls.TextBlock]) {
        if ($Node.Inlines.Count) { foreach ($i in @($Node.Inlines)) { Hide-PersonalText $i $Map } } else { $Node.Text = ConvertTo-AnonymousText $Node.Text $Map }
    }
    elseif ($Node -is [Windows.Controls.TextBox]) { $Node.Text = ConvertTo-AnonymousText $Node.Text $Map }
    elseif ($Node -is [Windows.Controls.RichTextBox]) { foreach ($b in @($Node.Document.Blocks)) { Hide-PersonalText $b $Map } }
    if ($Node -is [Windows.Media.Visual]) {
        for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Node); $i++) { Hide-PersonalText ([Windows.Media.VisualTreeHelper]::GetChild($Node, $i)) $Map }
    }
}

function Save-WindowImage([string]$Path) {
    # Animations d'apparition terminées avant l'image (sinon les cartes sont encore transparentes).
    Wait-Ui -State @{ Until = (Get-Date).AddMilliseconds(1800) } -Until { param($s) (Get-Date) -gt $s.Until }
    if ($env:XPHARE_ANONYME -eq '1') { Hide-PersonalText $Window (Get-AnonymousReplacements); $Window.UpdateLayout() }
    # Fenêtre entière : son contenu a une mise à l'échelle (taille de l'interface) qui le rognerait.
    $c = $Window
    $c.UpdateLayout()
    $w = [int][math]::Max(1, $c.ActualWidth); $h = [int][math]::Max(1, $c.ActualHeight)
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($c)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($Path)
    try { $enc.Save($fs) } finally { $fs.Dispose() }
}

function Invoke-SelfTest {
    $script:TroubleQuiet = $true
    # Sans animations d'apparition : vues complètes tout de suite, images fidèles.
    $script:LightMode = $true
    $results = New-Object System.Collections.ArrayList
    $step = {
        param([string]$Name, [scriptblock]$Do)
        $before = $script:SelfTestErrors
        try {
            & $Do
            Update-UI
            if ($script:SelfTestErrors -gt $before) { [void]$results.Add("ÉCHEC  $Name : erreur dans le journal") } else { [void]$results.Add("OK     $Name") }
        }
        catch {
            [void]$results.Add("ÉCHEC  $Name : $($_.Exception.Message)")
            # Emplacement de l'erreur (l'exception d'un événement WPF cache celle du script) : gardé dans le journal.
            $inner = $_.Exception; while ($inner.InnerException) { $inner = $inner.InnerException }
            Write-Log "  Autotest « $Name » : $($inner.Message) · $(($_.ScriptStackTrace -split "`n" | Select-Object -First 4) -join ' ← ')$(if ($inner.ErrorRecord) { ' · ' + $inner.ErrorRecord.InvocationInfo.PositionMessage })" 'WARN'
        }
    }
    & $step 'Vue du dossier de l''outil' { Select-Node $script:RootNode }
    & $step 'Panier' { Show-Basket -Quiet }
    & $step 'Vue Diagnostic' { Select-Node $script:DiagNode; if (-not $script:DiagBoxes['::search'].Children.Count) { throw 'zone de recherche absente' } }
    & $step 'Recherche « imprimante 0x80070643 »' { Invoke-DiagSearch 'imprimante bloque 0x80070643'; if (-not $script:DiagFound.Count) { throw 'aucun résultat' } }
    & $step 'Analyse Espace disque' { Invoke-DiagTheme 'Disk'; if (-not $script:DiagResults.Contains('Disk')) { throw 'pas de résultat' } }
    & $step 'Analyse Windows et sauvegarde' { Invoke-DiagTheme 'System'; if (-not $script:DiagResults.Contains('System')) { throw 'pas de résultat' } }
    & $step 'Analyse Journaux et fiabilité' { Invoke-DiagTheme 'Events'; if (-not $script:DiagResults.Contains('Events')) { throw 'pas de résultat' } }
    & $step 'Analyse Stabilité' { Invoke-DiagTheme 'Stability'; if (-not $script:DiagResults.Contains('Stability')) { throw 'pas de résultat' } }
    & $step 'Analyse Sécurité' { Invoke-DiagTheme 'Security'; if (-not $script:DiagResults.Contains('Security')) { throw 'pas de résultat' } }
    & $step 'Analyse Matériel (garantie comprise)' { Invoke-DiagTheme 'Hardware'; if (-not $script:DiagResults.Contains('Hardware')) { throw 'pas de résultat' } }
    & $step 'Outils des thèmes : fonctions présentes' {
        $missing = @(foreach ($k in $DiagThemes.Keys) { foreach ($t in @($DiagThemes[$k].Tools)) {
            foreach ($c in @($t[2].Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true))) {
                $name = $c.GetCommandName()
                if ($name -match '^[A-Z][a-z]+-[A-Z]' -and -not (Get-Command $name -ErrorAction SilentlyContinue)) { "$k · $($t[1]) : $name" }
                if ($name -eq 'Invoke-DiagFix' -and -not $DiagFixes.Contains("$($c.CommandElements[1].Value)")) { "$k · $($t[1]) : correction $($c.CommandElements[1].Value)" }
            } } })
        if ($missing.Count) { throw "introuvable : $($missing -join ', ')" }
    }
    & $step 'Un bouton de correction pour chaque point' {
        # Bouton affiché : correction connue (avec sa cible si elle en demande une), sinon réparation automatique du thème.
        $none = @(foreach ($k in $script:DiagResults.Keys) { foreach ($r in @($script:DiagResults[$k].Rows | Where-Object State -ne 'ok')) {
            $f = "$($r.Fix)"; $arg = $r.PSObject.Properties['FixArg'] -and $r.FixArg; $manual = $r.PSObject.Properties['Manual'] -and $r.Manual
            $ok = ($f -and $DiagFixes.Contains($f) -and ($arg -or -not $DiagFixes[$f].NeedsArg)) -or $manual -or "$($r.Id)" -like 'cat-*' -or @(Get-AutoRepairSteps $k).Count
            if (-not $ok) { "$k · $($r.Label)" } } })
        if ($none.Count) { throw "sans bouton : $($none -join ', ')" }
        $unknown = @($FallbackFixes | Where-Object { -not $DiagFixes.Contains($_.Fix) } | ForEach-Object Fix)
        if ($unknown.Count) { throw "corrections de secours inconnues : $($unknown -join ', ')" }
        $generic = @(foreach ($k in $script:DiagResults.Keys) { foreach ($r in @($script:DiagResults[$k].Rows | Where-Object { $_.State -ne 'ok' -and -not $_.Fix -and "$($_.Id)" -notlike 'cat-*' })) { "$k · $($r.Label)" } })
        Write-Log "Autotest : points avec la seule réparation automatique du thème : $(if ($generic.Count) { $generic -join ' · ' } else { 'aucun' })"
        $targets = @(foreach ($k in $script:DiagResults.Keys) { foreach ($r in @($script:DiagResults[$k].Rows | Where-Object { $_.State -ne 'ok' -and $_.PSObject.Properties['FixArg'] })) { "$($r.Fix)($($r.FixArg))" } })
        Write-Log "Autotest : corrections avec cible : $($targets -join ' · ')"
    }
    & $step 'Une solution pour chaque point analysé' {
        $none = @(foreach ($k in $script:DiagResults.Keys) { foreach ($r in @($script:DiagResults[$k].Rows | Where-Object State -ne 'ok')) { $s = Get-RowSolution $r $k; if (-not $s.Kind -or ($s.Kind -ne 'texte' -and -not $s.Text)) { "$k · $($r.Label)" } } })
        if ($none.Count) { throw "sans solution : $($none -join ', ')" }
        $n = @(foreach ($k in $script:DiagResults.Keys) { @($script:DiagResults[$k].Rows | Where-Object State -ne 'ok') }).Count
        Write-Log "Autotest : $n point(s) à vérifier ou en erreur, tous avec une solution"
    }
    & $step 'Image d''un thème avec « Que faire »' {
        foreach ($k in 'Events', 'System', 'Stability', 'Security', 'Hardware', 'Disk') {
            $box = $script:DiagBoxes[$k]; if (-not $box) { continue }
            Update-UI
            $y = $box.TransformToAncestor($ContentScroll.Content).Transform((New-Object Windows.Point 0, 0)).Y
            $ContentScroll.ScrollToVerticalOffset($y); Update-UI
            Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_theme_$k.png")
        }
    }
    & $step 'Bilan avant / après' { Update-DiagScore; if (-not $script:DiagBoxes['::score'].Children.Count) { throw 'bilan absent' } }
    & $step 'Points à surveiller' { Update-DiagWatch }
    & $step 'Mémoire du poste et du client' { Update-PosteMemoryBox; [void](Get-PosteMemoryLines (Get-CurrentPosteMemory)) }
    & $step 'Barre du diagnostic' {
        Update-DiagBar
        $m = Get-DiagToolMenus
        if (@($m.Keys).Count -ne 3) { throw "$(@($m.Keys).Count) menu(s) au lieu de 3" }
        foreach ($n in @($m.Keys)) { if (-not @($m[$n].Items).Count) { throw "menu $n vide" }; foreach ($t in $m[$n].Items) { if ($t[3] -isnot [scriptblock]) { throw "outil $($t[1]) sans action" } } }
        # Thèmes repliés puis dépliés : la barre perd puis retrouve leurs boutons (choix d'affichage remis comme avant).
        $was = $script:DiagThemesOpen
        try {
            Set-DiagThemesOpen $false; $closed = $script:DiagBoxes['::bar'].Children.Count
            Set-DiagThemesOpen $true; $open = $script:DiagBoxes['::bar'].Children.Count
            if ($open -ne $closed + 1) { throw "thèmes repliables : $closed bloc(s) repliés, $open dépliés" }
        }
        finally { Set-DiagThemesOpen $was }
    }
    & $step 'Image de la vue Diagnostic' {
        $ContentScroll.ScrollToTop(); Update-UI
        Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_diagnostic.png")
        # Barre des boutons puis bilan et thème analysé, amenés en haut de la zone visible.
        foreach ($part in '::bar', '::score') {
            $box = $script:DiagBoxes[$part]
            $y = $box.TransformToAncestor($ContentScroll.Content).Transform((New-Object Windows.Point 0, 0)).Y
            $ContentScroll.ScrollToVerticalOffset($y); Update-UI
            Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_diagnostic_$($part.Trim(':')).png")
        }
        # Bas de la barre : boutons d'outils (ticket, fin d'intervention, scénarios, photo, inventaire, catalogue…).
        $bar = $script:DiagBoxes['::bar']
        $top = $bar.TransformToAncestor($ContentScroll.Content).Transform((New-Object Windows.Point 0, 0)).Y
        $ContentScroll.ScrollToVerticalOffset([Math]::Max(0, $top + $bar.ActualHeight - $ContentScroll.ViewportHeight + 16)); Update-UI
        Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_diagnostic_outils.png")
    }
    & $step 'Mise à jour signée : acceptée ; altérée, non signée, autre clé ou plus ancienne refusée' {
        # Clé d'essai jetable : version suivante de ce fichier signée, puis variantes qui doivent toutes être refusées.
        $k = New-Object Security.Cryptography.RSACryptoServiceProvider 2048
        $other = New-Object Security.Cryptography.RSACryptoServiceProvider 2048
        try {
            $pub = $k.ToXmlString($false)
            $txt = [IO.File]::ReadAllText($ToolFile.FullName, [Text.Encoding]::UTF8) -replace '\r\n# XPhare-Signature: [A-Za-z0-9+/=]+\r\n$', "`r`n"
            $next = '2099.01.01.1'
            $txt = [regex]::Replace($txt, "(?m)^\`$ReleaseVersion = '[\d.]+'", "`$ReleaseVersion = '$next'")
            $make = { param([string]$t, [string]$v, $key, [string]$signedText)
                $ms = New-Object IO.MemoryStream
                $b = [byte[]]((New-Object Text.UTF8Encoding $true).GetPreamble() + [Text.Encoding]::UTF8.GetBytes($t))
                $ms.Write($b, 0, $b.Length)
                if ($key) {
                    $body = $ms.ToArray()
                    $src = if ($signedText) { $signedText } else { Get-ToolSignedText $v (Get-Sha256Hex $body) }
                    $l = [Text.Encoding]::ASCII.GetBytes("# XPhare-Signature: $([Convert]::ToBase64String($key.SignData([Text.Encoding]::UTF8.GetBytes($src), 'SHA256')))`r`n")
                    $ms.Write($l, 0, $l.Length)
                }
                , $ms.ToArray()
            }
            $good = & $make $txt $next $k
            $why = Test-ToolUpdateBytes $good (Get-Sha256Hex $good) $next $pub
            if ($why) { throw "version signée refusée : $why" }
            $cases = @(
                , @('non signée', (& $make $txt $next $null), 'non signée')
                , @('autre clé', (& $make $txt $next $other), 'signature invalide')
                , @('plus ancienne', (& $make ([regex]::Replace($txt, "(?m)^\`$ReleaseVersion = '[\d.]+'", "`$ReleaseVersion = '2000.01.01'")) '2000.01.01' $k), 'pas plus récente'))
            # Fichier modifié après signature : la signature de l'original est recollée sur le fichier changé.
            $orig = [byte[]]((New-Object Text.UTF8Encoding $true).GetPreamble() + [Text.Encoding]::UTF8.GetBytes($txt))
            $cases += , @('altérée', (& $make ($txt -replace '#region Configuration', "#region Configuration`r`n# ajout") $next $k (Get-ToolSignedText $next (Get-Sha256Hex $orig))), 'signature invalide')
            foreach ($c in $cases) {
                $w = Test-ToolUpdateBytes $c[1] '' '' $pub
                if ($w -notmatch $c[2]) { throw "version $($c[0]) : « $w » au lieu de « $($c[2]) »" }
            }
            if ((Test-ToolUpdateBytes $good '' '2099.01.01.2' $pub) -notmatch 'différent') { throw 'numéro annoncé différent accepté' }
            if ((Test-ToolUpdateBytes $good ('0' * 64) $next $pub) -notmatch 'empreinte') { throw 'empreinte différente acceptée' }
            if ((Test-ToolSignature $good '').Ok) { throw 'acceptée sans clé publique' }
            # Mode transitoire (aucune clé intégrée) : non signée acceptée si plus récente, jamais plus ancienne ni d'un autre numéro.
            if ($w = Test-ToolUpdateBytes $cases[0][1] '' $next '') { throw "mode transitoire : version plus récente refusée ($w)" }
            if ((Test-ToolUpdateBytes $cases[2][1] '' '' '') -notmatch 'pas plus récente') { throw 'mode transitoire : version plus ancienne acceptée' }
            if ((Test-ToolUpdateBytes $cases[0][1] '' '2099.01.01.2' '') -notmatch 'différent') { throw 'mode transitoire : numéro différent accepté' }
        }
        finally { $k.Dispose(); $other.Dispose() }
    }
    & $step 'Fluidité : logiciels installés lus vite et à l''identique, suivi sans tout redessiner' {
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $old = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName | ForEach-Object { "$($_.PSChildName)|$($_.DisplayName)|$($_.DisplayVersion)|$([int]($_.SystemComponent -eq 1))" } | Sort-Object)
        $new = @(Get-InstalledApps | ForEach-Object { "$($_.Key)|$($_.Name)|$($_.Version)|$([int]$_.System)" } | Sort-Object)
        $diff = @(Compare-Object $old $new)
        if ($diff.Count) { throw "lecture différente de l'ancienne ($($diff.Count) écart(s) : $(($diff | Select-Object -First 2 | ForEach-Object InputObject) -join ' ; '))" }
        $run = @{ History = @(); Active = @([pscustomobject]@{ Name = 'En cours'; StartedAt = (Get-Date).AddMinutes(-3) }); Queue = @() }
        [void](New-DiagListCard $run)
        if (@($run.ListTimes).Count -ne 1 -or "$($run.ListTimes[0].Run.Text)" -notmatch 'en cours') { throw 'durée en cours non retrouvée dans la liste' }
    }
    & $step 'Nettoyage, prévision du disque, éditeurs, message de la fiche' {
        foreach ($c in @(@(0.0, 0.03, $true), @(-0.1, 0.1, $true), @(0.0, 2.0, $false), @(-0.5, 4.0, $false), @(0.6, 2.0, $true), @(1.9, 2.0, $true))) {
            $v = Get-CleanupVerdict $c[0] $c[1]; if ($v.Ok -ne $c[2]) { throw "nettoyage $($c[0]) / $($c[1]) Go : $($v.Text)" }
        }
        if ((Get-CleanupVerdict 0.6 2).Text -notmatch 'sur 2,0 Go') { throw 'nettoyage partiel non annoncé' }
        . ([scriptblock]::Create($SignerCheckScript))
        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-SignedBy $ps 'Microsoft Corporation')) { throw 'éditeur Microsoft non reconnu' }
        foreach ($o in 'Microsoft', 'Microsoft Corp', 'Corporation', 'HP Inc.') { if (Test-SignedBy $ps $o) { throw "éditeur accepté à tort : $o" } }
        foreach ($s in (Get-HpiaPrepareScript @{ Exe = 'C:\SWSetup\HPIA\HPImageAssistant.exe'; Protected = $false }), (Get-HpiaPrepareScript @{ Download = $true; Protected = $false }), $SafetyScannerScript) {
            $err = $null; [void][Management.Automation.Language.Parser]::ParseInput($s, [ref]$null, [ref]$err); if (@($err).Count) { throw "script administrateur invalide : $($err[0].Message)" }
            if ($s -notmatch 'function Test-SignedBy') { throw 'contrôle d''éditeur absent d''un script administrateur' }
        }
        if ((Get-FicheToast @() @('E:\F')).Kind -ne 'err' -or (Get-FicheToast @('C:\F\a.txt') @('E:\F')).Kind -ne 'warn' -or (Get-FicheToast @('C:\F\a.txt', 'E:\F\a.txt') @('E:\F')).Kind -ne 'ok') { throw 'message de la fiche inexact' }
    }
    & $step 'Programmes d''une seule session, fichiers d''état sans demi-écriture' {
        $me = [Diagnostics.Process]::GetCurrentProcess().SessionId
        $mine = @(Get-SessionProcess powershell)
        if (-not @($mine | Where-Object Id -eq $PID).Count) { throw 'processus de l''outil absent de la liste' }
        if (@($mine | Where-Object SessionId -ne $me).Count) { throw 'processus d''une autre session dans la liste' }
        if ($me -ne 0 -and @(Get-SessionProcess services, lsass).Count) { throw 'processus des services de Windows dans la liste' }
        if (@(Get-SessionProcess xphare_inexistant).Count) { throw 'programme inexistant trouvé' }
        $tmp = Join-Path $env:TEMP ('XPhare_etat_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        try {
            $f = Join-Path $tmp 'a.json'
            foreach ($t in '{"a":"é1"}', '{"a":"é2 plus long"}', '{}') { Write-StateFile $f $t; if ([IO.File]::ReadAllText($f) -cne $t) { throw "contenu inattendu après écriture de $t" } }
            if ([IO.File]::ReadAllBytes($f)[0] -ne 0x7B) { throw 'marque d''encodage en trop' }
            # Fichier tenu par un autre programme : l'erreur remonte, l'ancien contenu reste, rien ne traîne à côté.
            $lock = [IO.File]::Open($f, 'Open', 'Read', 'None'); $failed = $false
            try { Write-StateFile $f '{"b":1}' } catch { $failed = $true } finally { $lock.Dispose() }
            if (-not $failed -or [IO.File]::ReadAllText($f) -cne '{}') { throw 'écriture refusée non signalée' }
            if (@(Get-ChildItem -LiteralPath $tmp).Count -ne 1) { throw 'fichier provisoire oublié' }
        }
        finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        $err = $null; [void][Management.Automation.Language.Parser]::ParseInput($DiskCleanBinScript, [ref]$null, [ref]$err)
        if (@($err).Count) { throw "script de la Corbeille invalide : $($err[0].Message)" }
        if ($DiskCleanBinScript -notmatch 'SystemDrive\\`\$Recycle\.Bin') { throw 'chemin de la Corbeille inattendu' }
    }
    & $step 'Attentes limitées, historique abîmé, administrateurs, fichiers CSV' {
        $sw = [Diagnostics.Stopwatch]::StartNew(); $why = ''
        try { $null = Invoke-InBackground -Script { Start-Sleep -Seconds 20 } -MaxMinutes 0.02 } catch { $why = $_.Exception.Message }
        if ($why -notmatch 'aucune réponse' -or $sw.Elapsed.TotalSeconds -gt 8) { throw "traitement bloqué non abandonné ($why, $($sw.Elapsed.TotalSeconds) s)" }
        if ("$(Invoke-InBackground -Script { 'fini' } -MaxMinutes 1)" -ne 'fini') { throw 'résultat perdu avec une durée limite' }
        # Les deux lectures doivent voir les mêmes comptes locaux (ADSI voit en plus les comptes Microsoft).
        $adsi = @(Get-LocalAdminNames -Adsi); if (-not $adsi.Count) { throw 'aucun administrateur lu par ADSI' }
        foreach ($n in @(Get-LocalAdminNames)) { if ($adsi -notcontains ($n -split '\\')[-1]) { throw "administrateur absent de la lecture ADSI : $n" } }
        foreach ($s in $AppRepairScript, $AppUninstallScript) {
            $err = $null; [void][Management.Automation.Language.Parser]::ParseInput($s, [ref]$null, [ref]$err); if (@($err).Count) { throw "script logiciel invalide : $($err[0].Message)" }
        }
        $tmp = Join-Path $env:TEMP ('XPhare_csv_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $saved = @{ Hist = $DiagHistoryFile; Cache = $script:DiagHistoryCache; Journal = $JournalFile }
        try {
            $f = Join-Path $tmp 'a.csv'
            Write-StateCsv $f @([pscustomobject]@{ Date = '2026-01-02T10:00:00'; Theme = 'T'; Label = 'Écran ; « test »'; State = 'warn'; Detail = "a`r`nb" })
            if ([IO.File]::ReadAllBytes($f)[0] -ne 0xEF) { throw 'CSV sans marque d''encodage' }
            $r = @(Import-Csv -LiteralPath $f -Delimiter ';' -Encoding UTF8)
            if ($r.Count -ne 1 -or $r[0].Label -ne 'Écran ; « test »' -or $r[0].Detail -ne "a`r`nb" -or $r[0].Date -ne '2026-01-02T10:00:00') { throw 'CSV relu différent' }
            # Fin de fichier abîmée (coupure de courant) : la ligne est ignorée, le reste est lu.
            [IO.File]::AppendAllText($f, "`"2026-01-`0`0`0`";`"T`";`"x`"`r`n")
            $script:DiagHistoryFile = $f; $script:DiagHistoryCache = $null; $script:JournalFile = $f
            $v = Get-DiagVisit 'T'
            if (-not $v -or $v.States['Écran ; « test »'] -ne 'warn') { throw 'visite précédente illisible avec un historique abîmé' }
            if (@(Get-DiagHistoryRows).Count -ne 1) { throw 'ligne abîmée gardée dans l''historique' }
            if (@(Get-JournalEntries).Count -ne 1) { throw 'ligne abîmée gardée dans le journal' }
            $k = Join-Path $tmp 'verrou.exe'; [IO.File]::WriteAllText($k, 'x')
            $lock = [IO.File]::Open($k, 'Open', 'Read', 'None')
            try { if (Get-FileSha256 $k) { throw 'empreinte annoncée pour un fichier illisible' } } finally { $lock.Dispose() }
            if ((Get-FileSha256 $k) -notmatch '^[0-9A-F]{64}$') { throw 'empreinte non relue une fois le fichier libéré' }
        }
        finally {
            $script:DiagHistoryFile = $saved.Hist; $script:DiagHistoryCache = $saved.Cache; $script:JournalFile = $saved.Journal
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    & $step 'Fiche : infos du poste lues à côté, identiques à la lecture directe' {
        $bg = Invoke-InBackground -Functions 'Get-PosteInfo', 'Get-BitLockerState' -Variables @{ IsAdmin = $IsAdmin } -Script { Get-PosteInfo }
        if ($bg -isnot [Collections.Specialized.OrderedDictionary]) { throw "résultat inattendu ($(if ($bg) { $bg.GetType().Name } else { 'vide' }))" }
        $direct = Get-PosteInfo
        foreach ($k in 'PC', 'N° série', 'Modèle', 'Windows', 'Domaine', 'BitLocker') { if ("$($bg[$k])" -ne "$($direct[$k])") { throw "« $k » différent : $($bg[$k]) / $($direct[$k])" } }
    }
    & $step 'Sécurité : Wi-Fi sans mot de passe, identifiants winget, session administrateur' {
        $s = New-DataBackupScript @() @('Wifi') 'C:\Temp\XPhare\essai'
        if ($s -match 'key=clear') { throw 'mots de passe Wi-Fi exportés en clair' }
        $xml = "<WLANProfile><name>Bureau</name><MSM><security><sharedKey>`r`n<keyType>passPhrase</keyType><protected>true</protected><keyMaterial>01000000D08C</keyMaterial>`r`n</sharedKey></security></MSM></WLANProfile>"
        if (($xml -replace '(?s)\s*<sharedKey>.*?</sharedKey>', '') -match 'keyMaterial') { throw 'clé Wi-Fi gardée dans le profil' }
        foreach ($ok in 'Google.Chrome', 'Mozilla.Firefox.fr', 'Adobe.Acrobat.Reader.64-bit', '7zip.7zip', 'Microsoft365') { if ($ok -cnotmatch $WingetIdPattern) { throw "identifiant winget valide refusé : $ok" } }
        foreach ($bad in '--source x', 'Chrome', '-Google.Chrome', 'A.B --override x', 'A.B;calc') { if ($bad -cmatch $WingetIdPattern) { throw "identifiant winget accepté : $bad" } }
        if ($AdminAgentMaxHours -gt 4) { throw "session administrateur : $AdminAgentMaxHours h" }
    }
    & $step 'Gérer · Sessions : lecture refusée signalée dans sa propre liste' {
        $sec = @(Get-ManageSessionsSections @{ Rds = @(); Smb = @(); Files = @(); Errors = @('fichiers ouverts : Accès refusé.'); Me = 0 })
        if ($sec[1].Note) { throw 'note des fichiers rattachée aux connexions' }
        if ("$($sec[2].Note)" -notmatch 'Accès refusé') { throw 'liste des fichiers ouverts sans sa note' }
    }
    & $step 'Guides' { if ($DiagGuides.Count -lt 4) { throw "$($DiagGuides.Count) guide(s)" } }
    & $step 'Rapport de diagnostic' { $f = Export-DiagReport; if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw 'fichier non créé' }; Move-Item -LiteralPath $f -Destination (Join-Path $LogDir "AutoTest_$($Stamp)_rapport.html") -Force }
    & $step 'Export JSON puis parc' {
        $j = Export-DiagJson; if (-not $j) { throw 'export non créé' }
        $dir = Join-Path $WorkDir ('AutoTest_' + [guid]::NewGuid().ToString('N').Substring(0, 6)); New-Item -ItemType Directory -Path $dir | Out-Null
        Move-Item -LiteralPath $j -Destination $dir
        # Le document exporté doit être relu comme un poste (clés de l'export et du parc alignées).
        $doc = Get-ChildItem -LiteralPath $dir -Filter 'Diagnostic_*.json' | Select-Object -First 1 | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json }
        $n = @((Measure-Parc @($doc)).Postes).Count
        if ($n -ne 1) { Remove-Item -LiteralPath $dir -Recurse -Force; throw "export relu : $n poste(s) au lieu de 1" }
        try { $p = Export-ParcReport $dir; if (-not $p -or -not (Test-Path -LiteralPath $p)) { throw 'parc non créé' }; Remove-Item -LiteralPath $p -Force } finally { Remove-Item -LiteralPath $dir -Recurse -Force }
    }
    & $step 'Code de périphérique « code 43 »' { Invoke-DiagSearch 'la webcam USB affiche code 43'; if ($script:DiagFound[0].Label -notlike 'Code 43 *') { throw "premier résultat : $($script:DiagFound[0].Label)" } }
    & $step 'Aperçu d''une correction' { $t = Get-FixPreviewText 'NetStack'; if ($t -notmatch 'point de restauration' -or $t -notmatch 'netsh') { throw 'aperçu incomplet' } }
    & $step 'Scénarios : étapes connues' { foreach ($k in $DiagScenarios.Keys) { if (@(Get-ScenarioSteps $DiagScenarios[$k] $DiagFixes).Count -ne @($DiagScenarios[$k].Steps).Count) { throw "scénario $k : correction inconnue" } }; Select-DiagScenario }
    & $step 'Ticket et fin d''intervention' {
        $script:TicketNumber = 'AUTOTEST-42'
        $f = Invoke-EndOfIntervention
        if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw 'rapport non créé' }
        if ((Get-Content -LiteralPath $f -Raw -Encoding UTF8) -notmatch 'AUTOTEST-42') { throw 'ticket absent du rapport' }
        Move-Item -LiteralPath $f -Destination (Join-Path $LogDir "AutoTest_$($Stamp)_fin.html") -Force
        $m = Get-ReportMailParts; if ($m.Subject -notmatch 'AUTOTEST-42' -or $m.Body -notmatch '/ 100') { throw 'mail incomplet' }
    }
    & $step 'Photo du système puis comparaison' {
        $f = Save-SystemSnapshot; if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw 'photo non enregistrée' }
        try { Compare-WithSnapshot; if (-not $script:SnapshotDiff) { throw 'comparaison absente' } } finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
    & $step 'Inventaire du poste' {
        $f = Export-PosteInventory; if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw 'inventaire non créé' }
        Move-Item -LiteralPath $f -Destination (Join-Path $LogDir "AutoTest_$($Stamp)_inventaire.html") -Force
        Remove-Item -LiteralPath ($f -replace '\.html$', '.csv') -Force -ErrorAction SilentlyContinue
    }
    & $step 'Audit de sécurité (ANSSI / NIS2)' {
        $f = Export-SecurityAudit -NoQuestions; if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw 'rapport non créé' }
        $t = Get-Content -LiteralPath $f -Raw -Encoding UTF8
        if ($t -notmatch 'Audit de sécurité informatique' -or $t -notmatch 'Pare-feu' -or $t -notmatch 'Question non pos(é|&#233;)e') { throw 'rapport incomplet' }
    }
    & $step 'Page pour le client' {
        $f = Export-ClientHandover; if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw 'page non créée' }
        $t = Get-Content -LiteralPath $f -Raw -Encoding UTF8
        if ($t -notmatch 'Votre intervention' -or $t -notmatch 'AUTOTEST-42' -or $t -match '−12') { throw 'page incomplète ou trop technique' }
        Move-Item -LiteralPath $f -Destination (Join-Path $LogDir "AutoTest_$($Stamp)_client.html") -Force
    }
    & $step 'Score expliqué' {
        $rows = @(foreach ($k in @($script:DiagResults.Keys)) { $script:DiagResults[$k].Rows })
        $d = Get-HealthScoreDetail $rows
        if ((Get-HealthScore $rows) -lt 100 -and $d -notmatch '−\d') { throw 'détail absent alors que le score est sous 100' }
        Write-Log "Autotest : détail du score · $($d -replace "`n", ' | ')"
    }
    & $step 'Éditeur du catalogue' {
        $doc = Read-CatalogDocument $CatalogFile
        $norm = { param($t) (($t -replace '
', "`n").TrimEnd("`n")) }
        if ((& $norm (ConvertTo-CatalogText $doc @($doc.Rows))) -ne (& $norm ((Read-TextAnyEncoding $CatalogFile)))) { throw 'relecture du catalogue non identique' }
        Show-CatalogEditor
    }
    & $step 'Intégrité' { [void](Get-IntegrityState) }
    & $step 'Corrections : plusieurs en même temps, familles séparées, sans fenêtre' {
        # Script administrateur remplacé (rien n'est modifié sur le poste), dans les files comme dans la fenêtre.
        # Lancées d'un coup : l'heure, la réparation d'un logiciel (échec simulé), Visual C++ (même famille que la
        # réparation : doit l'attendre), IP et DNS (réseau), puis une action de menu (dans la fenêtre).
        $seen = [hashtable]::Synchronized(@{ Running = 0; Max = 0; Calls = 0; Visible = $false; Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
        $script:DiagTestSeen = $seen
        $essai = Join-Path $LogDir 'AutoTest_essai.exe'
        [IO.File]::WriteAllText($essai, '')
        $fake = @'
param([string]$CmdText, [switch]$Visible, [switch]$Follow, [string[]]$Plan, [switch]$NoElevate)
$s = $DiagTestSeen
$name = "$script:CurrentItemName"
[Threading.Monitor]::Enter($s)
try { $s.Calls++; $s.Running++; if ($s.Running -gt $s.Max) { $s.Max = $s.Running }; if ($Visible) { $s.Visible = $true }; [void]$s.Log.Add("+$name") } finally { [Threading.Monitor]::Exit($s) }
Start-Sleep -Milliseconds 8000
[Threading.Monitor]::Enter($s)
try { $s.Running--; [void]$s.Log.Add("-$name") } finally { [Threading.Monitor]::Exit($s) }
if ($CmdText -match 'AutoTest_essai') { $script:ElevatedError = 'échec simulé par l''autotest'; return 1 }
$script:ElevatedError = $null
0
'@
        $script:DiagLaneFunctions['Invoke-Elevated'] = $fake
        ${function:Invoke-Elevated} = [scriptblock]::Create($fake)
        $e0 = $script:SelfTestErrors
        try {
            Invoke-DiagFix 'TimeSync' ''
            Invoke-DiagFix 'AppRepair' '' $essai
            Invoke-DiagFix 'VcRedist' ''
            Invoke-DiagFix 'DnsRenew' ''
            Invoke-QueuedAction 'Action de menu (autotest)' { param($d) if ((Invoke-Elevated "'$d'") -ne 0) { throw 'échec' }; 'terminée' } 'essai'
            # Même correction sur le même logiciel, par son nom seul : refusée (déjà en cours).
            Invoke-DiagFix 'AppRepair' '' 'AutoTest_essai.exe'
            $snap = @{ Running = $script:DiagRunning.Count; Queued = $script:DiagQueue.Count; Head = $FollowHead.Text
                       List = ($script:DiagRun.ListCard.FindName("Lines").Children | ForEach-Object { "$($_.ToolTip)" }) -join " | " }
            Update-UI; Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_en_cours.png")
            $until = (Get-Date).AddSeconds(120)
            while (($script:DiagRunning.Count -or $script:DiagQueue.Count -or $script:DiagDoneList.Count) -and (Get-Date) -lt $until) {
                Invoke-DiagLanePump; Update-UI; Start-Sleep -Milliseconds 100
            }
            if ($script:DiagRunning.Count -or $script:DiagQueue.Count) { throw "file non terminée après 2 min : $($script:DiagRunning.Count) en cours, $($script:DiagQueue.Count) en attente" }
        }
        finally { $script:DiagLaneFunctions.Remove('Invoke-Elevated'); Remove-Item -LiteralPath $essai -Force -ErrorAction SilentlyContinue }
        $log = @($seen.Log)
        Write-Log "Autotest : ordre des corrections · $($log -join ' ')"
        # Une seule erreur attendue au journal : l'échec simulé.
        if ($script:SelfTestErrors - $e0 -ne 1) { throw "$($script:SelfTestErrors - $e0) erreur(s) au journal au lieu de 1 (échec simulé)" }
        $script:SelfTestErrors = $e0
        if ($seen.Visible) { throw 'correction lancée dans une fenêtre visible' }
        if ($seen.Calls -ne 5) { throw "$($seen.Calls) action(s) lancée(s) au lieu de 5" }
        if ($seen.Max -lt 2 -or $seen.Max -gt $DiagMaxParallel) { throw "$($seen.Max) correction(s) en même temps (attendu : 2 à $DiagMaxParallel)" }
        if ($snap.Running -ne 3 -or $snap.Queued -ne 2) { throw "au lancement : $($snap.Running) en cours, $($snap.Queued) en attente (attendu 3 et 2)" }
        if ($snap.Head -notmatch '3 EN COURS.*2 EN ATTENTE' -or $snap.List -notmatch '(?s)Visual C\+\+.*Action de menu') { throw "en-tête ou liste sans la file : $($snap.Head) · liste : $($snap.List)" }
        # Familles : Visual C++ (Windows Installer) seulement après la fin de la réparation du logiciel.
        $endRepair = [array]::IndexOf($log, '-Réparer le logiciel · AutoTest_essai.exe'); $startVc = [array]::IndexOf($log, '+Installer Visual C++')
        if ($endRepair -lt 0 -or $startVc -lt $endRepair) { throw "Visual C++ lancé pendant la réparation du logiciel (même famille) : $($log -join ' ')" }
        $h = @($script:DiagRun.History)
        $bad = @($h | Where-Object { -not $_.Ok })
        if ($h.Count -ne 5 -or $bad.Count -ne 1 -or $bad[0].Name -notlike '*AutoTest_essai.exe') { throw "bilan inattendu : $(($h | ForEach-Object { "$($_.Name)=$($_.Ok)" }) -join ', ')" }
        if ("$($FollowPanel.Visibility)" -ne 'Visible' -or -not $script:DiagRun.Finished) { throw 'bilan non affiché à la fin de la file' }
        if ("$($script:DiagRun.ListCard.FindName('Close').Visibility)" -ne 'Visible') { throw 'bouton Fermer absent à la fin' }
        Write-Log "Autotest : en cours · $($snap.Head) · fin : $($FollowHead.Text)"
        Update-UI; Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_bilan_corrections.png")
        Stop-DiagFollow
        if ("$($FollowPanel.Visibility)" -ne 'Collapsed') { throw 'panneau resté affiché après Fermer' }
        # Boutons des points : « ✓ Réparé à … » après une réussite, « ✕ Échec » après un échec, plus « Réparer » comme si de rien n'était.
        $ok = New-CheckRow ([pscustomobject]@{ Label = 'Heure'; State = 'warn'; Detail = 'd'; Fix = 'TimeSync' }) ''
        $ko = New-CheckRow ([pscustomobject]@{ Label = 'Essai'; State = 'warn'; Detail = 'd'; Fix = 'AppRepair'; FixArg = $essai }) ''
        $tOk = $ok.FindName('FixText').Text; $tKo = $ko.FindName('FixText').Text
        if ($tOk -notlike '✓ Réparé à*' -or $tKo -notlike '✕ Échec*') { throw "boutons après correction : « $tOk » et « $tKo »" }
        Write-Log "Autotest : boutons après correction : « $tOk » · « $tKo »"
        $script:FixState.Clear(); Update-FixButtons
    }
    & $step 'Parties repliables, étiquette qui suit la correction, points OK affichés' {
        $click = { param($El) $ev = New-Object Windows.Input.MouseButtonEventArgs ([Windows.Input.Mouse]::PrimaryDevice), 0, 'Left'; $ev.RoutedEvent = [Windows.UIElement]::MouseLeftButtonUpEvent; $El.RaiseEvent($ev) }
        $panel = New-Object Windows.Controls.StackPanel
        $h1 = New-SectionHeader '01' 'Essai · 3 à voir' 'E9D9'; $h2 = New-SectionHeader '02' 'Autre' 'E9D9'
        $a = New-Object Windows.Controls.TextBlock; $b = New-Object Windows.Controls.TextBlock; $c = New-Object Windows.Controls.TextBlock
        $b.Visibility = 'Collapsed'
        foreach ($x in $h1, $a, $b, $h2, $c) { [void]$panel.Children.Add($x) }
        & $click $h1
        if ("$($a.Visibility)" -ne 'Collapsed' -or "$($c.Visibility)" -ne 'Visible') { throw 'partie non repliée, ou la suivante repliée avec' }
        & $click $h1
        if ("$($a.Visibility)" -ne 'Visible' -or "$($b.Visibility)" -ne 'Collapsed') { throw 'partie mal dépliée' }
        Switch-Fold 'arbre>SUIVI'; Update-TreeFolds
        if ("$($script:HelpNode.TreeItem.Visibility)" -ne 'Collapsed' -or "$($script:DiagNode.TreeItem.Visibility)" -ne 'Visible') { throw 'section du menu de gauche mal repliée' }
        Switch-Fold 'arbre>SUIVI'; Update-TreeFolds
        # Étiquette : en attente, en cours, réparé.
        $row = New-CheckRow ([pscustomobject]@{ Label = 'Essai'; State = 'err'; Detail = '3 fois en 7 jours'; Fix = 'TimeSync' }) ''
        foreach ($st in @('queued', 'EN ATTENTE'), @('running', 'EN COURS'), @('ok', 'RÉPARÉ'), @('', 'ERREUR')) {
            Set-FixState (Get-FixKey 'TimeSync' '' '' 'Essai') $st[0]
            Set-FixButtonState $row.FindName('Fix')
            if ($row.FindName('BadgeText').Text -ne $st[1]) { throw "étiquette « $($row.FindName('BadgeText').Text) » au lieu de « $($st[1]) »" }
        }
        # Bouton « Afficher aussi les points OK » : vrai clic.
        $keep = $script:DiagHideOk
        $pref = (Get-ItemProperty -LiteralPath $DiagDisplayKey -ErrorAction SilentlyContinue).MasquerOK
        if (-not @($script:DiagResults.Values | ForEach-Object { $_.Rows } | Where-Object State -eq 'ok').Count) { throw 'aucun point OK pour l''essai' }
        Select-Node $script:DiagNode
        Set-DiagHideOk $true
        $count = { @($DiagThemes.Keys | ForEach-Object { $script:DiagBoxes[$_].Children.Count } | Measure-Object -Sum)[0].Sum }
        $before = & $count
        $btn = $script:DiagBoxes['::todo'].Children[1].Children[0]
        $btn.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        $after = & $count
        Write-Log "Autotest : points OK : $before bloc(s) masqués, $after affichés, défilement à $([int]$ContentScroll.VerticalOffset)"
        Set-DiagHideOk $keep
        if ($null -eq $pref) { Remove-ItemProperty -LiteralPath $DiagDisplayKey -Name MasquerOK -ErrorAction SilentlyContinue }
        if ($after -le $before) { throw "bouton des points OK sans effet ($before, $after)" }
        Update-UI; Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_fleches.png")
    }
    & $step 'Corrections : retirer de la file, tout arrêter, compte rendu, espaces réutilisés, ligne regroupée' {
        $fake2 = @'
param([string]$CmdText, [switch]$Visible, [switch]$Follow, [string[]]$Plan, [switch]$NoElevate)
Start-Sleep -Milliseconds 6000
$script:ElevatedError = $null
0
'@
        $script:DiagLaneFunctions['Invoke-Elevated'] = $fake2
        ${function:Invoke-Elevated} = [scriptblock]::Create($fake2)
        $log0 = $script:DiagSessionLog.Count
        $b = "$LogDir\AutoTest_b.exe"
        try {
            # « Tout corriger » : Visual C++ et la réparation d'un logiciel (même famille) puis l'heure ; aucune question.
            Add-BulkFixJobs @(
                [pscustomobject]@{ Key = 'VcRedist|'; Fix = 'VcRedist'; Theme = ''; Arg = ''; RowLabel = 'a' }
                [pscustomobject]@{ Key = "AppRepair|$b"; Fix = 'AppRepair'; Theme = ''; Arg = $b; RowLabel = 'b' }
                [pscustomobject]@{ Key = 'TimeSync|'; Fix = 'TimeSync'; Theme = ''; Arg = ''; RowLabel = 'c' })
            $q = @($script:DiagQueue)
            if ($q.Count -ne 1 -or $q[0].Id -ne 'AppRepair') { throw "file inattendue : $(($q | ForEach-Object Name) -join ', ') · en cours : $(($script:DiagRunning | ForEach-Object Name) -join ', ')" }
            Update-FollowPanel; Update-UI
            if (-not @($script:DiagRun.ListCard.FindName('Lines').Children | Where-Object { $_ -is [Windows.Controls.Grid] }).Count) { throw 'bouton « Retirer » absent de la tâche en attente' }
            if ("$($script:DiagRun.ListCard.FindName('StopAll').Visibility)" -ne 'Visible') { throw 'bouton « Tout arrêter » absent' }
            Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_file_retirer.png")
            Remove-DiagQueuedItem $q[0].Item
            if ($script:DiagQueue.Count) { throw 'tâche en attente non retirée' }
            Stop-DiagAll
            $act = @($script:DiagRun.Active)
            if (@($act | Where-Object { $StopRequests.ContainsKey((Get-StopKey $_)) }).Count -ne $act.Count) { throw 'arrêt non demandé pour toutes les tâches en cours' }
            $until = (Get-Date).AddSeconds(60)
            while (($script:DiagRunning.Count -or $script:DiagQueue.Count -or $script:DiagDoneList.Count) -and (Get-Date) -lt $until) { Invoke-DiagLanePump; Update-UI; Start-Sleep -Milliseconds 100 }
            if ($script:DiagRunning.Count) { throw 'corrections encore en cours après 1 min' }
        }
        finally { $script:DiagLaneFunctions.Remove('Invoke-Elevated') }
        $skip = @($script:DiagRun.History | Where-Object { $_.Skipped })
        if ($skip.Count -ne 1 -or $skip[0].Name -notlike '*AutoTest_b.exe') { throw "tâche retirée non notée « non lancée » : $(($script:DiagRun.History | ForEach-Object { "$($_.Name)=$($_.Skipped)" }) -join ', ')" }
        if ($script:DiagLanePool.Count -lt 1) { throw 'espaces d''exécution non gardés pour les corrections suivantes' }
        if ($script:DiagSessionLog.Count -lt $log0 + 2 -or (Get-DiagSessionText) -notmatch 'Installer Visual C\+\+') { throw 'compte rendu de la séance incomplet' }
        Write-Log "Autotest : espaces d'exécution gardés : $($script:DiagLanePool.Count) · compte rendu : $($script:DiagSessionLog.Count) ligne(s)"
        Stop-DiagFollow
        # Un même logiciel signalé trois fois : une carte, deux corrections différentes (un seul « Réparer le logiciel »).
        $rows = New-Object Collections.ArrayList
        [void]$rows.Add([pscustomobject]@{ Label = 'Plantages de AutoTest_g.exe'; State = 'err'; Detail = '3 fois en 7 jours'; Fix = 'AppRepair'; FixArg = 'C:\X\AutoTest_g.exe' })
        [void]$rows.Add([pscustomobject]@{ Label = 'Erreur .NET de AutoTest_g.exe'; State = 'warn'; Detail = 'd'; Fix = 'AppRepair'; FixArg = 'AutoTest_g.exe' })
        [void]$rows.Add([pscustomobject]@{ Label = 'Service AutoTest_g'; State = 'warn'; Detail = 'd'; Fix = 'ServiceRestart'; FixArg = 'AutoTest_g' })
        $el = New-CheckGroupRow @{ Key = 'autotest_g'; Rows = $rows } 'Stability'
        $n = $el.FindName('More').Children.Count
        if ($n -ne 2 -or $el.FindName('LabelText').Text -notmatch '3 points') { throw "ligne regroupée : $n bouton(s), titre « $($el.FindName('LabelText').Text) »" }
        $script:FixState.Clear(); $script:DiagBulkKeys.Clear(); Update-FixButtons
        # Bouton neuf : libellé affiché, effet annoncé au survol ; outil à ouvrir reconnaissable à son icône.
        $fresh = New-CheckRow ([pscustomobject]@{ Label = 'Heure'; State = 'warn'; Detail = 'd'; Fix = 'TimeSync' }) ''
        $tool = New-CheckRow ([pscustomobject]@{ Label = 'TPM'; State = 'warn'; Detail = 'd'; Fix = 'TpmOpen' }) ''
        if ($fresh.FindName('FixText').Text -ne $DiagFixes.TimeSync.Label) { throw "libellé du bouton : « $($fresh.FindName('FixText').Text) »" }
        if ("$($fresh.FindName('Fix').ToolTip)" -notmatch 'Modifie le poste') { throw 'effet de la correction absent de l''info-bulle' }
        if ($tool.FindName('FixIcon').Text -eq $fresh.FindName('FixIcon').Text -or "$($tool.FindName('Fix').ToolTip)" -notmatch 'rien n''est modifié') { throw 'outil à ouvrir non distingué d''une correction' }
    }
    & $step 'Corrections : réparation système une seule fois et en dernier, logiciel installé reconnu, Xbox' {
        # Une tâche qui occupe tout empêche la file de partir pendant l'essai.
        $busy = @{ Kind = 'Action'; Name = 'AutoTest'; Groups = @('*') }
        $try0 = $script:SystemRepairTry
        $script:SystemRepairTry = $null
        [void]$script:DiagRunning.Add($busy)
        try {
            $r = @((Request-SystemRepairLast 'Services'), (Request-SystemRepairLast 'Events'))
            Add-DiagJob @{ Kind = 'Fix'; Id = 'SystemRepair'; Theme = 'System'; Arg = ''; Name = 'x'; Quiet = $true }
            if (($r -join ',') -ne 'en dernier,en dernier' -or @($script:DiagQueue | Where-Object { $_.Id -eq 'SystemRepair' }).Count -ne 1) { throw "réparation système ajoutée plusieurs fois : $($r -join ',')" }
            $sys = @($script:DiagQueue | Where-Object { $_.Id -eq 'SystemRepair' })[0]
            $dns = @{ Kind = 'Fix'; Id = 'DnsRenew'; Groups = @('Network'); Lane = $true; Name = 'y' }
            [void]$script:DiagQueue.Add($dns)
            $script:DiagRunning.Remove($busy)
            if ((Test-DiagJobCanStart $sys) -or -not (Test-DiagJobCanStart $dns)) { throw 'la réparation système ne passe pas après les autres corrections' }
            $script:DiagQueue.Remove($dns)
            if (-not (Test-DiagJobCanStart $sys)) { throw 'la réparation système ne part pas quand elle est seule' }
            $script:DiagQueue.Clear(); $script:SystemRepairTry = Get-Date
            if ((Request-SystemRepairLast 'Services') -ne 'déjà faite' -or $script:DiagQueue.Count) { throw 'réparation système relancée alors qu''elle a déjà tourné' }
        }
        finally { $script:DiagQueue.Clear(); $script:DiagRunning.Remove($busy); $script:SystemRepairTry = $try0; $script:SystemRepairThemes = @(); $script:FixState.Clear(); Stop-DiagFollow }
        # Un seul logiciel correspond au dossier du programme : il doit être reconnu.
        . ([scriptblock]::Create($AppFinderScript + $MsiCleanScript))
        . ([scriptblock]::Create("function Get-ItemProperty { [pscustomobject]@{ DisplayName = 'AutoTest Entrée'; UninstallString = 'x' } }; function Get-CimInstance { }"))
        if ((Find-XApp 'C:\Program Files\AutoTest Entrée\x64\service.exe').DisplayName -ne 'AutoTest Entrée') { throw 'logiciel installé non reconnu par le dossier de son programme' }
        if ((Find-XApp 'AutoTest Entrée').DisplayName -ne 'AutoTest Entrée') { throw 'logiciel installé non reconnu par son nom' }
        if ((Get-XMsiPacked '{9F5D508B-EA43-4FA2-B0B6-8158A389442B}') -ne 'B805D5F934AE2AF40B6B18853A9844B2') { throw 'identifiant Windows Installer mal converti' }
        foreach ($sc in $GamingRepairScript, $GamingRemoveScript, $AppLeftoverScript) { $err = $null; [void][Management.Automation.Language.Parser]::ParseInput($sc, [ref]$null, [ref]$err); if (@($err).Count) { throw "script administrateur invalide : $($err[0].Message)" } }
        # GameInput et Xbox Service en échec : une seule ligne, plus de « Désinstaller ».
        $rows = @(foreach ($n in 'Microsoft GameInput', 'Xbox Service', 'Autre') { $x = New-DiagRow "Installation qui échoue : $n" 'err' '18 fois en 7 jours' 'AppUninstall' "evt-msiinstaller-11714-$n"; $x | Add-Member NoteProperty FixArg $n; $x | Add-Member NoteProperty LastSeen (Get-Date); $x })
        $merged = @(Merge-GamingRows $rows $true)
        if ($merged.Count -ne 2 -or $merged[1].Fix -ne 'GamingRepair' -or $merged[1].Detail -notmatch '^18 fois') { throw "lignes Xbox : $(($merged | ForEach-Object { "$($_.Label)=$($_.Fix)" }) -join ', ')" }
        if (@(Merge-GamingRows $rows $false).Count -ne 1) { throw 'lignes Xbox gardées sans Gaming Services' }
    }
    & $step 'Corrections : tâche devenue inutile ignorée, journal CBS lu depuis la dernière vérification' {
        # Correction en attente sur un logiciel désinstallé pendant la séance : non lancée, notée « plus nécessaire ».
        $script:DiagRemoved['AutoTest_retire.exe'] = Get-Date
        $job = @{ Kind = 'Fix'; Id = 'AppRepair'; Arg = 'C:\Programmes\Retire\AutoTest_retire.exe'; QueuedAt = (Get-Date).AddMinutes(-1) }
        $why = Get-DiagJobObsolete $job
        $script:DiagRemoved.Remove('AutoTest_retire.exe')
        if ($why -notmatch 'désinstallé') { throw "tâche d'un logiciel désinstallé non écartée : « $why »" }
        if (Test-CbsCorrupt "x CSI Payload Corrupt y`n[SR] Beginning Verify and Repair transaction`n[SR] Verify complete") { throw 'ancienne corruption du journal CBS encore comptée' }
        if (-not (Test-CbsCorrupt "[SR] Beginning Verify`nCannot repair member file x")) { throw 'corruption non réparée non vue' }
    }
    & $step 'Diagnostic : la page ne bouge pas pendant une mise à jour' {
        # Page défilée, puis mise à jour après une correction (blocs du haut redessinés) : le bloc lu reste au même endroit.
        Select-Node $script:DiagNode; Update-UI
        $key = @($script:DiagResults.Keys | Select-Object -Last 1)[0]
        if (-not $key) { throw 'aucune analyse affichée' }
        $ContentScroll.ScrollToVerticalOffset(600); Update-UI
        $a = Get-ScrollAnchor
        if (-not $a) { throw 'aucun bloc visible' }
        $before = $a.El.TranslatePoint((New-Object Windows.Point 0, 0), $ContentScroll).Y
        Update-DiagView $key; Update-UI
        $after = $a.El.TranslatePoint((New-Object Windows.Point 0, 0), $ContentScroll).Y
        if ([math]::Abs($after - $before) -gt 2) { throw "bloc lu déplacé de $([int]($after - $before)) px" }
        Write-Log "Autotest : défilement gardé ($([int]$before) px → $([int]$after) px, décalage $([int]$ContentScroll.VerticalOffset))"
    }
    & $step $CheckLabel {
        # Analyse en arrière-plan : attente des résultats (2 minutes au plus), puis image de la jauge et de « pourquoi ce score ».
        $script:LastChecks = $null
        Select-Node $script:CheckNode
        $until = (Get-Date).AddMinutes(2)
        while ($null -eq $script:LastChecks -and (Get-Date) -lt $until) { Update-UI; Start-Sleep -Milliseconds 200 }
        if ($null -eq $script:LastChecks) { throw 'contrôle non terminé en 2 minutes' }
        Update-UI; $ContentScroll.ScrollToTop(); Update-UI
        Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_controle.png")
        Write-Log "Autotest : $($CheckLabel.ToLower()), score $(Get-HealthScore (@($script:LastChecks) + @($script:LastAlerts))) / 100"
    }
    & $step 'Fin de panier : contrôle affiché d''abord, fiche écrite ensuite' {
        # Dossiers de la fiche déviés vers un dossier d'essai : rien n'est écrit dans les vraies fiches ni sur une clé.
        $saved = @{ Sheet = $script:SheetDir; Key = $script:FicheKeyDir; Fn = (Get-Item function:Get-KeyFicheDirs).ScriptBlock }
        $tmp = Join-Path $env:TEMP ('XPhare_essai_fiche_' + [guid]::NewGuid().ToString('N'))
        try {
            $script:SheetDir = $tmp; $script:FicheKeyDir = $tmp
            Set-Item function:script:Get-KeyFicheDirs { @() }
            $script:AutoFiche = $true
            $sw = [Diagnostics.Stopwatch]::StartNew()
            Complete-Check $script:LastChecks $script:CheckToken
            $shown = $sw.ElapsedMilliseconds
            if (Test-Path -LiteralPath $tmp) { throw 'fiche écrite avant l''affichage du contrôle' }
            if (-not $ContentPanel.Children.Count) { throw 'contrôle non affiché' }
            Wait-Ui -State @{ Dir = $tmp; Until = (Get-Date).AddSeconds(60) } -Until { param($s) @(Get-ChildItem -LiteralPath $s.Dir -Filter '*-XPhare-*.txt' -ErrorAction SilentlyContinue).Count -or (Get-Date) -gt $s.Until } -Ms 200
            if (-not @(Get-ChildItem -LiteralPath $tmp -Filter '*-XPhare-*.txt' -ErrorAction SilentlyContinue).Count) { throw 'fiche non écrite en 60 secondes' }
            Wait-Ui -State @{ Until = (Get-Date).AddMilliseconds(800) } -Until { param($s) (Get-Date) -gt $s.Until }
            Write-Log "Autotest : contrôle affiché en $shown ms, fiche écrite après $($sw.ElapsedMilliseconds) ms"
        }
        finally {
            $script:SheetDir = $saved.Sheet; $script:FicheKeyDir = $saved.Key
            Set-Item function:script:Get-KeyFicheDirs $saved.Fn
            $script:AutoFiche = $false
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    & $step 'Vue Serveur (vue d''ensemble, consoles, surveillance de nuit)' {
        # Affichée directement (le nœud n'existe que sur un serveur) ; attente de la vue d'ensemble, puis image.
        Show-Server
        $until = (Get-Date).AddMinutes(1)
        while (-not $script:ServerOverviewDone -and (Get-Date) -lt $until) { Update-UI; Start-Sleep -Milliseconds 200 }
        if (-not $script:ServerOverviewDone) { throw 'vue d''ensemble non terminée en 1 minute' }
        Update-UI; $ContentScroll.ScrollToTop(); Update-UI
        Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_serveur.png")
    }
    & $step 'Vue Poste (vue d''ensemble, outils Windows)' {
        # Par l'arborescence sur un poste (barre de sélection visible sur l'image), directement sur un serveur.
        if ($script:PosteNode) { Select-Node $script:PosteNode } else { Show-Poste }
        $until = (Get-Date).AddMinutes(1)
        while (-not $script:PosteOverviewDone -and (Get-Date) -lt $until) { Update-UI; Start-Sleep -Milliseconds 200 }
        if (-not $script:PosteOverviewDone) { throw 'vue d''ensemble du poste non terminée en 1 minute' }
        Update-UI; $ContentScroll.ScrollToTop(); Update-UI
        Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_poste.png")
    }
    & $step 'Vues GÉRER du serveur (lecture, sections, erreurs de droits affichées)' {
        # Toutes les vues, même sans le rôle sur ce poste : la lecture doit finir et la vue s'afficher (données ou message).
        foreach ($k in @($ManageViews.Keys)) {
            Show-ManageView $k
            $until = (Get-Date).AddMinutes(1)
            while (-not $script:ManageDone -and (Get-Date) -lt $until) { Update-UI; Start-Sleep -Milliseconds 200 }
            if (-not $script:ManageDone) { throw "vue $k non terminée en 1 minute" }
            Update-UI
            if (-not $ContentPanel.Children.Count) { throw "vue $k vide" }
            if ($k -in 'Sessions', 'Shares') { $ContentScroll.ScrollToTop(); Update-UI; Save-WindowImage (Join-Path $LogDir "AutoTest_$($Stamp)_gerer_$k.png") }
            Write-Log "Autotest : vue Gérer $k affichée ($((@($script:ManageRows) | ForEach-Object { @($_.Rows).Count } | Measure-Object -Sum).Sum) ligne(s))"
        }
    }
    & $step 'Historique' { Select-Node $script:HistNode }
    & $step 'Aide' { Select-Node $script:HelpNode }
    & $step 'Retour au diagnostic' { Select-Node $script:DiagNode }
    $failed = @($results | Where-Object { $_ -like 'ÉCHEC*' }).Count
    $script:SelfTestFailed = $failed -gt 0
    $out = Join-Path $LogDir "AutoTest_$Stamp.txt"
    $lines = @("XPhare $ToolVersion · test automatique de l'interface · $('{0:dd/MM/yyyy HH:mm}' -f (Get-Date))", '') + @($results) + @('', "$($results.Count - $failed) réussi(s), $failed en échec · journal : $LogFile")
    [IO.File]::WriteAllLines($out, [string[]]$lines, (New-Object Text.UTF8Encoding $true))
    Write-Log "Test automatique : $($results.Count - $failed) réussi(s), $failed en échec · $out" $(if ($failed) { 'ERROR' } else { 'INFO' })
    $Window.Close()
}
#endregion

