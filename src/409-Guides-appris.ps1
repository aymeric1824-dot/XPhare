#region Guides appris : ce qu'un technicien a fait à la main devient un guide pour les suivants
# En fin d'intervention, le technicien peut noter les étapes qui ont réglé le problème. Elles sont gardées dans le
# dossier de l'outil (XPhare_Guides_proposes.csv, la clé passe de poste en poste) et dans le dossier commun s'il est
# réglé ; elles apparaissent tout de suite dans la recherche (« Guide proposé ») et parmi les règles suggérées de
# l'éditeur du catalogue, pour être validées. Ligne : date;poste;thème;problème;étape 1 | étape 2 | …
$LearnedGuidesName = 'XPhare_Guides_proposes.csv'
$LearnedGuidesFile = Join-Path $RootPath $LearnedGuidesName
$LearnedMaxSteps = 12
$LearnedMaxLength = 200

# Texte saisi → étapes : séparées par | ou par des retours à la ligne, nettoyées (pas de ; ni de |), 12 au plus.
function Split-LearnedSteps([string]$Text) {
    @("$Text" -split '\s*\|\s*|\r?\n' | ForEach-Object { ($_ -replace '[;|]', ',' -replace '\s+', ' ').Trim() } | Where-Object { $_ } |
        ForEach-Object { if ($_.Length -gt $LearnedMaxLength) { $_.Substring(0, $LearnedMaxLength) } else { $_ } } | Select-Object -First $LearnedMaxSteps)
}

function ConvertTo-LearnedGuideLine([datetime]$Date, [string]$Pc, [string]$Theme, [string]$Problem, [string[]]$Steps) {
    $clean = { param($s) ("$s" -replace '[;|\r\n]', ' ' -replace '\s+', ' ').Trim() }
    '{0};{1};{2};{3};{4}' -f $Date.ToString('s'), (& $clean $Pc), (& $clean $Theme), (& $clean $Problem), (($Steps | ForEach-Object { & $clean $_ }) -join ' | ')
}

function ConvertFrom-LearnedGuideLine([string]$Line) {
    $f = $Line -split ';', 5
    if ($f.Count -lt 5 -or $f[0] -notmatch '^\d{4}-\d\d-\d\dT' -or -not $f[3].Trim()) { return $null }
    $steps = @(Split-LearnedSteps $f[4])
    if (-not $steps.Count) { return $null }
    @{ Date = $f[0]; Pc = $f[1]; Theme = $f[2]; Problem = $f[3].Trim(); Steps = $steps }
}

# Entrée → guide (même forme que ceux du catalogue). Une seule étape : vérification ajoutée pour en faire un pas-à-pas.
function ConvertTo-LearnedGuide($Entry) {
    $title = if ($Entry.Problem.Length -gt 80) { $Entry.Problem.Substring(0, 80) } else { $Entry.Problem }
    $steps = @($Entry.Steps)
    if ($steps.Count -lt 2) { $steps += 'Vérifier avec l''utilisateur que le problème est réglé' }
    @{ Id = 'appris-' + (ConvertTo-DiagSlug $title); Title = $title; Steps = $steps; Theme = $Entry.Theme; Words = $Entry.Problem; Source = 'appris' }
}

# Entrées des fichiers (dossier de l'outil puis dossier commun), sans doublon (même problème et mêmes étapes).
function Read-LearnedGuides([string[]]$Files) {
    $seen = @{}
    foreach ($f in @($Files | Where-Object { $_ -and (Test-Path -LiteralPath $_) })) {
        foreach ($l in @(Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction SilentlyContinue)) {
            $e = ConvertFrom-LearnedGuideLine $l
            if (-not $e) { continue }
            $k = (ConvertTo-DiagSlug $e.Problem) + '|' + (ConvertTo-DiagSlug ($e.Steps -join ' '))
            if (-not $seen.ContainsKey($k)) { $seen[$k] = $e; $e }
        }
    }
}

function Get-LearnedGuideFiles { @($LearnedGuidesFile) + @(if ($SolutionShare) { Join-Path $SolutionShare $LearnedGuidesName }) }

# Guides appris ajoutés à ceux de l'outil (recherche, liste des guides), sauf titre déjà présent.
function Register-LearnedGuides {
    foreach ($e in @(Read-LearnedGuides (Get-LearnedGuideFiles))) {
        $g = ConvertTo-LearnedGuide $e
        if (@($DiagGuides | Where-Object { $_.Id -eq $g.Id -or (ConvertTo-DiagSlug $_.Title) -eq (ConvertTo-DiagSlug $g.Title) }).Count) { continue }
        $g.ThemeKey = if ($g.Theme -and $DiagThemes.Contains($g.Theme)) { $g.Theme } else { '' }
        [void]$DiagGuides.Add($g)
    }
}

function Save-LearnedGuide([string]$Problem, [string]$StepsText, [string]$Theme) {
    $steps = @(Split-LearnedSteps $StepsText)
    $problem = ("$Problem" -replace '[;|\r\n]', ' ' -replace '\s+', ' ').Trim()
    if (-not $steps.Count -or -not $problem) { return $null }
    $line = ConvertTo-LearnedGuideLine (Get-Date) $env:COMPUTERNAME $Theme $problem $steps
    $utf8 = New-Object Text.UTF8Encoding $true
    foreach ($f in (Get-LearnedGuideFiles)) {
        try { [IO.File]::AppendAllText($f, $line + "`r`n", $utf8); Write-Log "Guide proposé enregistré : $f" }
        catch { Write-Log "Guide proposé non enregistré dans $f : $($_.Exception.Message)" 'WARN' }
    }
    Register-LearnedGuides
    $line
}

# Question posée en fin d'intervention (laissée vide = rien n'est noté).
function Request-LearnedGuide {
    $problem = Get-DiagProblemText
    if (-not $problem) { $problem = "$(Show-XInput 'Problème réglé, en quelques mots (ex. « Scanner du copieur vers un dossier ») :' 'XPhare · Partager la solution')".Trim() }
    if (-not $problem) { return }
    $steps = "$(Show-XInput "Si vous avez réglé « $problem » à la main, notez ce que vous avez fait pour les prochains techniciens.`nÉtapes séparées par | (laisser vide sinon) :" 'XPhare · Partager la solution')"
    if (-not $steps.Trim()) { return }
    $theme = if ($script:DiagSymptom -and @($script:DiagSymptom.Keys).Count) { @($script:DiagSymptom.Keys)[0] } else { '' }
    if (Save-LearnedGuide $problem $steps $theme) { Show-Toast 'Merci : la solution est proposée aux autres techniciens (recherche et catalogue)' 'ok' }
}

# Guides appris pas encore dans le catalogue → lignes Guide à proposer dans l'éditeur.
function Get-LearnedGuideSuggestions($Entries, $Guides) {
    foreach ($e in @($Entries)) {
        $g = ConvertTo-LearnedGuide $e
        if (@($Guides | Where-Object { $_.Source -ne 'appris' -and ((ConvertTo-DiagSlug $_.Title) -eq (ConvertTo-DiagSlug $g.Title)) }).Count) { continue }
        [pscustomobject]@{ Title = "Guide proposé : $($g.Title)"; Detail = "Noté le $($e.Date.Substring(0, 10)) sur $($e.Pc) · $($g.Steps.Count) étapes"
                           Row = [pscustomobject]@{ Type = 'Guide'; Nom = $g.Title; Libellé = ($g.Steps -join ' | '); Coché = ''; Thème = $e.Theme; Correction = ''; 'Mots-clés' = ''; Si = '' } }
    }
}

try { Register-LearnedGuides } catch { Write-Log "Guides proposés illisibles : $($_.Exception.Message)" 'WARN' }
#endregion
