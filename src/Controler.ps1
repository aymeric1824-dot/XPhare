<#
    Controler.ps1 : contrôle du code assemblé, lancé par Construire.ps1 avant d'écrire XPhare.ps1. Lecture seule.
    Chaque règle correspond à une famille de défauts déjà rencontrée : un seul cas bloque la construction.

    Exception justifiée : ajouter en fin de ligne  # controle-ok : <raison>
    Code de sortie : 0 = rien trouvé, 1 = au moins un défaut.
#>
param([Parameter(Mandatory)][string]$Fichier)

$texte = [IO.File]::ReadAllText($Fichier, [Text.Encoding]::UTF8)
$lignes = $texte -split "`r`n|`r|`n"
$erreurs = $null; $jetons = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($texte, [ref]$jetons, [ref]$erreurs)
$trouves = New-Object Collections.Generic.List[object]

function Add-Defaut([string]$Regle, [int]$Ligne, [string]$Detail) {
    if ($lignes[$Ligne - 1] -match '# controle-ok : \S') { return }
    $trouves.Add([pscustomobject]@{ Regle = $Regle; Ligne = $Ligne; Detail = $Detail })
}
function Get-Commandes($Racine) { @($Racine.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.GetCommandName() }) }
# Tous les éléments du script, rangés par type une fois pour toutes (parcours unique).
$parType = @{}
foreach ($n in $ast.FindAll({ $true }, $true)) {
    $k = $n.GetType().Name
    if (-not $parType.ContainsKey($k)) { $parType[$k] = New-Object Collections.ArrayList }
    [void]$parType[$k].Add($n)
}
function Find-Noeud([string[]]$Type) { foreach ($t in $Type) { $parType[$t] } }

$fonctions = @{}
foreach ($f in Find-Noeud 'FunctionDefinitionAst') { $fonctions[$f.Name] = $f }
$commandes = Get-Commandes $ast

# Toutes les fonctions appelées, de proche en proche, à partir de $Departs.
$appels = @{}
function Get-Appelees([string[]]$Departs) {
    $vues = @{}; $file = New-Object Collections.Generic.Queue[string]
    foreach ($d in $Departs) { $file.Enqueue($d) }
    while ($file.Count) {
        $g = $file.Dequeue()
        if ($vues.ContainsKey($g) -or -not $fonctions.ContainsKey($g)) { continue }
        $vues[$g] = $true
        if (-not $appels.ContainsKey($g)) { $appels[$g] = @(Get-Commandes $fonctions[$g] | ForEach-Object { $_.GetCommandName() } | Select-Object -Unique) }
        foreach ($h in $appels[$g]) { $file.Enqueue($h) }
    }
    @($vues.Keys)
}

# --- 1. Commande qui n'existe nulle part (faute de frappe, fonction renommée). Modules absents d'un poste : listés.
$absentes = '^(Get|Set|New|Remove|Add|Enable|Disable|Unlock|Reset|Search|Sync|Start|Stop|Restart|Checkpoint|Restore|Invoke|Install|Uninstall|Resume|Suspend|Test|Move|Export|Clear|Approve|Update)-(AD|Dns|Dhcp|GPO|GP|VM|WB|Wsus|RD|Web|IIS|Dfs|Fsrm|WindowsFeature|Sql|Printer|SmbShare|Cluster|Vhd)'
$dansTextes = @{}
foreach ($m in [regex]::Matches($texte, '(?im)\bfunction\s+([\w-]+)')) { $dansTextes[$m.Groups[1].Value] = $true }
$connues = @{}
function Test-Commande([string]$Nom) {
    if ($fonctions.ContainsKey($Nom) -or $dansTextes.ContainsKey($Nom) -or $Nom -notmatch '^[A-Za-z]+-[A-Za-z0-9]+$' -or $Nom -match $absentes) { return $true }
    if (-not $connues.ContainsKey($Nom)) { $connues[$Nom] = [bool](Get-Command $Nom -ErrorAction SilentlyContinue) }
    $connues[$Nom]
}
foreach ($c in $commandes) {
    $g = $c.GetCommandName()
    if (-not (Test-Commande $g)) { Add-Defaut 'commande inconnue' $c.Extent.StartLineNumber $g }
}

# --- 2. Paramètre qui n'existe pas sur une fonction de l'outil (PowerShell l'ignore sans rien dire).
$communs = 'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'ErrorVariable', 'OutVariable'
foreach ($c in $commandes) {
    $g = $c.GetCommandName()
    if (-not $fonctions.ContainsKey($g)) { continue }
    $pars = @(@($fonctions[$g].Parameters) + @($fonctions[$g].Body.ParamBlock.Parameters) | Where-Object { $_ } | ForEach-Object { $_.Name.VariablePath.UserPath })
    foreach ($e in $c.CommandElements) {
        if ($e.GetType().Name -ne 'CommandParameterAst' -or $e.ParameterName -in $communs) { continue }
        if (-not @($pars | Where-Object { $_ -like "$($e.ParameterName)*" }).Count) { Add-Defaut 'paramètre inconnu' $e.Extent.StartLineNumber "$g -$($e.ParameterName)" }
    }
}

# --- 3. Traitement en arrière-plan auquel il manque une fonction (échec au moment où elle est appelée).
function Get-Argument($Commande, [string]$Nom) {
    $els = $Commande.CommandElements
    for ($i = 0; $i -lt $els.Count - 1; $i++) { if ($els[$i].GetType().Name -eq 'CommandParameterAst' -and $els[$i].ParameterName -eq $Nom) { return $els[$i + 1] } }
}
$listes = @{}
foreach ($x in Find-Noeud 'AssignmentStatementAst') {
    if ($x.Left.Extent.Text -match '^\$(\w+(?:Helpers|Functions))$') { $nom = $Matches[1]; $listes[$nom] = @([regex]::Matches($x.Right.Extent.Text, "'([A-Za-z]+-[A-Za-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value }) }
}
function Get-Noms([string]$Code) {
    [regex]::Matches($Code, "'([A-Za-z]+-[A-Za-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value }
    foreach ($m in [regex]::Matches($Code, '\$(\w+)')) { if ($listes.ContainsKey($m.Groups[1].Value)) { $listes[$m.Groups[1].Value] } }
}
foreach ($c in $commandes | Where-Object { $_.GetCommandName() -in 'Invoke-InBackground', 'Start-InBackground' }) {
    $bloc = Get-Argument $c 'Script'; $liste = Get-Argument $c 'Functions'
    if (-not $bloc -or $bloc.GetType().Name -ne 'ScriptBlockExpressionAst') { continue }   # script fabriqué : thèmes, contrôlés ci-dessous
    $donnees = @(if ($liste) { Get-Noms $liste.Extent.Text })
    $besoin = Get-Appelees (@($donnees) + @(Get-Commandes $bloc | ForEach-Object { $_.GetCommandName() }))
    $manque = @($besoin | Where-Object { $_ -notin $donnees } | Sort-Object)
    if ($manque.Count) { Add-Defaut 'fonction absente en arrière-plan' $c.Extent.StartLineNumber ($manque -join ', ') }
}
# Thèmes du diagnostic : Fn + Needs + fonctions communes.
$themes = 0
foreach ($h in Find-Noeud 'HashtableAst') {
    $cle = @{}; foreach ($kv in $h.KeyValuePairs) { $cle[$kv.Item1.Extent.Text] = $kv.Item2.Extent.Text }
    if ("$($cle['Fn'])" -notmatch "^'(Get-Diag\w+)'$") { continue }
    $fn = $Matches[1]; $themes++
    if (-not $fonctions.ContainsKey($fn)) { Add-Defaut 'fonction absente en arrière-plan' $h.Extent.StartLineNumber "thème : $fn n'existe pas"; continue }
    $donnees = @($fn, 'Get-MainIPv4') + $listes['DiagHelpers'] + @(if ($cle['Needs']) { Get-Noms $cle['Needs'] })
    $manque = @(Get-Appelees $donnees | Where-Object { $_ -notin $donnees } | Sort-Object)
    if ($manque.Count) { Add-Defaut 'fonction absente en arrière-plan' $h.Extent.StartLineNumber "$fn : $($manque -join ', ')" }
}
if ($themes -lt 10) { Add-Defaut 'contrôle impossible' 1 "seulement $themes thème(s) reconnu(s) : adapter Controler.ps1" }

# --- 4. Élément de la fenêtre masqué par une variable locale du même nom (portée dynamique).
$elements = @{}
foreach ($m in [regex]::Matches($texte, "(?s)foreach \(\`$n in ('Shell'.*?)\) \{")) { foreach ($q in [regex]::Matches($m.Groups[1].Value, "'(\w+)'")) { $elements[$q.Groups[1].Value] = $true } }
if ($elements.Count -lt 10) { Add-Defaut 'contrôle impossible' 1 'liste des éléments de la fenêtre introuvable : adapter Controler.ps1' }
foreach ($x in Find-Noeud 'AssignmentStatementAst', 'ForEachStatementAst', 'ParameterAst') {
    $v = switch ($x.GetType().Name) { 'ForEachStatementAst' { $x.Variable } 'ParameterAst' { $x.Name } default { $x.Left } }
    if ($v.GetType().Name -eq 'VariableExpressionAst' -and $elements.ContainsKey($v.VariablePath.UserPath)) { Add-Defaut 'élément de fenêtre masqué' $x.Extent.StartLineNumber "`$$($v.VariablePath.UserPath)" }
}

# --- 5. Scripts écrits en texte (exécutés à part ou en administrateur) : syntaxe et commandes.
foreach ($s in Find-Noeud 'StringConstantExpressionAst') {
    if ("$($s.StringConstantType)" -ne 'SingleQuotedHereString') { continue }
    $x = $s.Parent; while ($x -and $x.GetType().Name -notin 'AssignmentStatementAst', 'FunctionDefinitionAst') { $x = $x.Parent }
    if (-not $x -or $x.GetType().Name -ne 'AssignmentStatementAst' -or $x.Left.Extent.Text -notmatch 'Script$') { continue }
    $e = $null; $j = $null
    $sous = [Management.Automation.Language.Parser]::ParseInput($s.Value, [ref]$j, [ref]$e)
    if (@($e).Count) { Add-Defaut 'script invalide' $s.Extent.StartLineNumber $e[0].Message }
    foreach ($c in Get-Commandes $sous) {
        $g = $c.GetCommandName()
        if (-not (Test-Commande $g)) { Add-Defaut 'commande inconnue' ($s.Extent.StartLineNumber + $c.Extent.StartLineNumber) "$g (dans un script)" }
    }
}

# --- 6 à 8 : ligne par ligne.
$fichiersEtat = '\$(?:script:)?(DiagHistoryFile|JournalFile|SnapshotFile|BaselineFile|SharedBasketFile|CatalogFile|GlpiSecretFile|LightTweaksFile|HashFile)\b'
for ($n = 1; $n -le $lignes.Count; $n++) {
    $l = $lignes[$n - 1]
    if ($l -match '^\s*#') { continue }
    # 6. Téléchargement sans durée limite : attente sans fin si le serveur ne répond plus.
    if ($l -match 'Invoke-(WebRequest|RestMethod)\s' -and $l -notmatch '-TimeoutSec') { Add-Defaut 'téléchargement sans limite' $n $l.Trim() }
    # 7. Boucle qui attend un programme sans durée limite.
    if ($l -match 'while\s*\(\s*\(?\s*Get-Process\b' -and $l -notmatch 'Get-Date|Elapsed|-lt') { Add-Defaut 'attente sans limite' $n $l.Trim() }
    # 8. Fichier d'état réécrit directement : une coupure le perd. Passer par Write-StateFile ou Write-StateCsv.
    if ($l -match $fichiersEtat -and $l -match 'WriteAll(Text|Lines|Bytes)\(|Export-Csv|Set-Content|Out-File' -and $l -notmatch '-Append') { Add-Defaut 'écriture non protégée' $n $l.Trim() }
    # 19. Jours arrondis (2 jours et demi donnent 3) : compter des dates ou des jours entiers.
    if ($l -match '\[int\]\s*(\(.*\)|\$[\w.]+)\.TotalDays') { Add-Defaut 'jours arrondis' $n $l.Trim() }
    # 20. Réponse de netsh lue directement : accents et espaces abîmés selon la version de Windows. Passer par Get-NetshLines.
    if ($l -match '&\s*netsh(\.exe)?\s+(wlan|winhttp)\s+show') { Add-Defaut 'netsh lu directement' $n $l.Trim() }
}

# --- 9. Date lue dans un fichier sans vérification : une ligne abîmée arrête le traitement.
foreach ($x in Find-Noeud 'ConvertExpressionAst') {
    if ($x.Type.TypeName.FullName -ne 'datetime' -or $x.Child.GetType().Name -ne 'MemberExpressionAst' -or $x.Child.Extent.Text -notmatch '^\$[\w:]+\.(Date|Created|Debut|Le)$') { continue }
    $p = $x.Parent; $protege = $false
    while ($p -and $p.GetType().Name -ne 'FunctionDefinitionAst') {
        if ($p.GetType().Name -eq 'TryStatementAst') { $protege = $true; break }
        $p = $p.Parent
    }
    # Contrôle du format dans la même fonction, ou lignes déjà filtrées par une fonction qui le fait.
    if (-not $protege -and $p -and $p.Extent.Text -notmatch "match '\^\\d\{4\}-|Get-JournalEntries|Get-DiagHistoryRows") { Add-Defaut 'date non vérifiée' $x.Extent.StartLineNumber "$($p.Name) : $($x.Extent.Text)" }
}

# Fonction qui contient un élément ($null au niveau du script), et noms de variables définis dans un morceau de code.
function Get-Fonction($x) { while ($x) { if ($x -is [Management.Automation.Language.FunctionDefinitionAst]) { return $x }; $x = $x.Parent } }
$definis = @{}; $lues = @{}
function Read-Variables([string]$Cle, $Racine) {
    if ($definis.ContainsKey($Cle)) { return }
    $d = @{}; $l = @{}
    foreach ($x in $Racine.FindAll({ $true }, $true)) {
        $v = $null
        switch ($x.GetType().Name) {
            'AssignmentStatementAst' { foreach ($z in $x.Left.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) { $d[($z.VariablePath.UserPath -replace '^(script|local):', '')] = 1 } }
            'ForEachStatementAst'    { $d[$x.Variable.VariablePath.UserPath] = 1 }
            'ParameterAst'           { $d[$x.Name.VariablePath.UserPath] = 1 }
            'VariableExpressionAst'  { $v = $x.VariablePath.UserPath -replace '^(script|local):', '' }
        }
        if ($v -and $v -notmatch $automatiques -and -not $l.ContainsKey($v)) { $l[$v] = $x.Extent.StartLineNumber }
    }
    $definis[$Cle] = $d; $lues[$Cle] = $l
}
$automatiques = '^((env|using|function|global|variable):.*|_|args|this|true|false|null|input|matches|error|host|home|pid|pshome|psversiontable|psscriptroot|pscommandpath|myinvocation|lastexitcode|pwd|psitem|\?|\$|\^|psboundparameters|sender|executioncontext|stacktrace|profile|ofs|psculture|psuiculture|\w+preference)$'
$auScript = @{}
foreach ($x in Find-Noeud 'AssignmentStatementAst') {
    $dansFn = [bool](Get-Fonction $x)
    foreach ($z in $x.Left.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) {
        if ($z.VariablePath.UserPath -match '^script:(.+)') { $auScript[$Matches[1]] = 1 } elseif (-not $dansFn) { $auScript[$z.VariablePath.UserPath] = 1 }
    }
}
foreach ($x in Find-Noeud 'ForEachStatementAst') { if (-not (Get-Fonction $x)) { $auScript[$x.Variable.VariablePath.UserPath] = 1 } }

# --- 11. Variable de l'outil lue en arrière-plan sans y être transmise : elle y est vide, sans message.
function Find-Absentes([string[]]$Cles, [string[]]$Transmises, [int]$Ligne) {
    $d = @{}; foreach ($k in $Cles) { foreach ($v in $definis[$k].GetEnumerator()) { $d[$v.Key] = 1 } }
    foreach ($k in $Cles) {
        foreach ($v in $lues[$k].GetEnumerator()) {
            if ($d.ContainsKey($v.Key) -or $v.Key -in $Transmises -or $lignes[$v.Value - 1] -match '# controle-ok : \S') { continue }
            Add-Defaut 'variable absente en arrière-plan' $Ligne "`$$($v.Key), lue ligne $($v.Value)"
        }
    }
}
function Read-Appelees([string[]]$Departs) { foreach ($g in @(Get-Appelees $Departs)) { Read-Variables $g $fonctions[$g]; $g } }
$transmisesThemes = @()
foreach ($c in $commandes | Where-Object { $_.GetCommandName() -in 'Invoke-InBackground', 'Start-InBackground' }) {
    $bloc = Get-Argument $c 'Script'; $liste = Get-Argument $c 'Functions'; $vars = Get-Argument $c 'Variables'
    $passees = @(if ($vars) { foreach ($h in $vars.FindAll({ param($n) $n -is [Management.Automation.Language.HashtableAst] }, $true)) { $h.KeyValuePairs | ForEach-Object { $_.Item1.Extent.Text } } })
    $fnParente = Get-Fonction $c
    if ($fnParente -and $fnParente.Name -eq 'Invoke-DiagTheme') { $transmisesThemes = $passees }
    if (-not $bloc -or $bloc.GetType().Name -ne 'ScriptBlockExpressionAst') { continue }
    if ($vars -and -not $passees.Count -and $vars.Extent.Text -notmatch '^@\{\s*\}$') { continue }   # table préparée ailleurs
    $cle = "bloc$($c.Extent.StartOffset)"; Read-Variables $cle $bloc
    Find-Absentes (@($cle) + @(Read-Appelees @(if ($liste) { Get-Noms $liste.Extent.Text }))) $passees $c.Extent.StartLineNumber
}
if (-not $transmisesThemes.Count) { Add-Defaut 'contrôle impossible' 1 'variables transmises aux thèmes introuvables : adapter Controler.ps1' }
foreach ($h in Find-Noeud 'HashtableAst') {
    $cle = @{}; foreach ($kv in $h.KeyValuePairs) { $cle[$kv.Item1.Extent.Text] = $kv.Item2.Extent.Text }
    if ("$($cle['Fn'])" -notmatch "^'(Get-Diag\w+)'$") { continue }
    $fn = $Matches[1]
    Find-Absentes @(Read-Appelees (@($fn, 'Get-MainIPv4') + $listes['DiagHelpers'] + @(if ($cle['Needs']) { Get-Noms $cle['Needs'] }))) $transmisesThemes $h.Extent.StartLineNumber
}

# --- 12. Résultat unique : sous PowerShell 5.1, un objet seul n'a pas de .Count. Entourer l'affectation de @( ).
$renvoieListe = @{}
foreach ($f in $fonctions.Values) { if ($f.Body.Extent.Text -match '(?m)(^|return|;)\s*, ?[\$@]') { $renvoieListe[$f.Name] = $true } }
function Test-SansTableau($Droite) {
    if ($Droite -is [Management.Automation.Language.ForEachStatementAst]) { return $true }
    if ($Droite -is [Management.Automation.Language.IfStatementAst]) { return $Droite.Extent.Text -match '@\(|\|' }
    if ($Droite -isnot [Management.Automation.Language.PipelineAst]) { return $false }
    $e = $Droite.PipelineElements
    if ($e.Count -gt 1) { return $e[$e.Count - 1].Extent.Text -notmatch '(?i)-First 1\b|-Last 1\b|^Measure-Object|^ConvertTo-Json|^ConvertFrom-Json|^Out-' }
    if ($e[0] -isnot [Management.Automation.Language.CommandAst]) { return $false }
    if ("$($e[0].InvocationOperator)" -eq 'Ampersand') { return $true }
    $g = $e[0].GetCommandName()
    $g -and $fonctions.ContainsKey($g) -and -not $renvoieListe.ContainsKey($g)
}
foreach ($f in $fonctions.Values) {
    $risque = @{}; $sur = @{}
    foreach ($x in $f.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] }, $true)) {
        if ($x.Left -isnot [Management.Automation.Language.VariableExpressionAst] -or "$($x.Operator)" -ne 'Equals') { continue }
        $v = $x.Left.VariablePath.UserPath
        if (Test-SansTableau $x.Right) { $risque[$v] = $x.Extent.StartLineNumber } elseif ($x.Right.Extent.Text -match "^@\(\s*\`$$([regex]::Escape($v))\s*\)$") { $sur[$v] = $true }
    }
    if (-not $risque.Count) { continue }
    foreach ($x in $f.FindAll({ param($n) $n -is [Management.Automation.Language.MemberExpressionAst] -and "$($n.Member)" -eq 'Count' }, $true)) {
        if ($x.Expression -isnot [Management.Automation.Language.VariableExpressionAst]) { continue }
        $v = $x.Expression.VariablePath.UserPath
        if (-not $risque.ContainsKey($v) -or $sur.ContainsKey($v) -or $lignes[$risque[$v] - 1] -match '# controle-ok : \S') { continue }
        Add-Defaut 'résultat unique mal compté' $x.Extent.StartLineNumber "$($f.Name) : `$$v (affectée ligne $($risque[$v]))"
    }
}

# --- 13. Écriture dans un try sans -ErrorAction Stop : son échec n'atteint jamais le catch et passe pour réussi.
$ecritures = 'Set-ItemProperty', 'New-ItemProperty', 'Copy-Item', 'Move-Item', 'New-Item', 'Set-Content', 'Rename-Item', 'Start-Service', 'Set-Service', 'Restart-Service', 'Register-ScheduledTask', 'Set-Acl', 'Export-Csv', 'Import-Csv', 'Compress-Archive', 'Expand-Archive'
foreach ($c in $commandes) {
    if ($c.GetCommandName() -notin $ecritures -or $c.Extent.Text -match '-ErrorAction') { continue }
    $x = $c.Parent
    while ($x) {
        if ($x -is [Management.Automation.Language.TryStatementAst] -and $x.CatchClauses.Count -and $c.Extent.EndOffset -le $x.Body.Extent.EndOffset) { Add-Defaut 'échec jamais vu' $c.Extent.StartLineNumber $c.Extent.Text; break }
        $x = $x.Parent
    }
}

# --- 14. Deux fonctions de même nom au même niveau : la seconde remplace la première.
$noms = @{}
foreach ($f in Find-Noeud 'FunctionDefinitionAst') {
    $x = $f.Parent; while ($x.Parent -and $x -isnot [Management.Automation.Language.ScriptBlockAst]) { $x = $x.Parent }
    $k = "$($x.Extent.StartOffset)|$($x.Extent.EndOffset)|$($f.Name)"
    if ($noms.ContainsKey($k)) { Add-Defaut 'fonction en double' $f.Extent.StartLineNumber "$($f.Name), déjà ligne $($noms[$k])" }
    $noms[$k] = $f.Extent.StartLineNumber
}

# --- 15. Paramètre inconnu d'une commande de Windows (échec à l'exécution seulement).
$cmdlets = @{}
foreach ($c in $commandes) {
    $g = $c.GetCommandName()
    if ($fonctions.ContainsKey($g)) { continue }
    if (-not $cmdlets.ContainsKey($g)) {
        $k = Get-Command $g -ErrorAction SilentlyContinue | Select-Object -First 1
        if ("$($k.CommandType)" -eq 'Alias') { $k = $k.ResolvedCommand }
        $cmdlets[$g] = if ("$($k.CommandType)" -in 'Cmdlet', 'Function' -and $k.Parameters) { @($k.Parameters.Keys) + @($k.Parameters.Values | ForEach-Object { $_.Aliases }) } else { $null }
    }
    if (-not $cmdlets[$g] -or $g -match '-ItemProperty$') { continue }   # -Type du registre : paramètre dynamique
    foreach ($e in $c.CommandElements) {
        if ($e -is [Management.Automation.Language.CommandParameterAst] -and -not @($cmdlets[$g] | Where-Object { $_ -like "$($e.ParameterName)*" }).Count) { Add-Defaut 'paramètre inconnu' $e.Extent.StartLineNumber "$g -$($e.ParameterName)" }
    }
}

# --- 16. Variable réservée de PowerShell écrasée, ou « continue » / « break » hors d'une boucle (arrête plus que prévu).
foreach ($x in Find-Noeud 'AssignmentStatementAst', 'ForEachStatementAst', 'ParameterAst') {
    $v = switch ($x.GetType().Name) { 'ForEachStatementAst' { $x.Variable } 'ParameterAst' { $x.Name } default { $x.Left } }
    if ($v -is [Management.Automation.Language.VariableExpressionAst] -and $v.VariablePath.UserPath -in 'args', 'input', 'matches', 'event', 'error', 'host', 'pid', 'profile', 'home', 'this') { Add-Defaut 'variable réservée' $x.Extent.StartLineNumber "`$$($v.VariablePath.UserPath)" }
}
$arrets = 'ForEachStatementAst', 'ForStatementAst', 'WhileStatementAst', 'DoWhileStatementAst', 'DoUntilStatementAst', 'SwitchStatementAst', 'ScriptBlockExpressionAst', 'FunctionDefinitionAst', 'TrapStatementAst'
foreach ($n in Find-Noeud 'ContinueStatementAst', 'BreakStatementAst') {
    $x = $n.Parent; while ($x -and $x.GetType().Name -notin $arrets) { $x = $x.Parent }
    if (-not $x -or $x.GetType().Name -in 'ScriptBlockExpressionAst', 'FunctionDefinitionAst') { Add-Defaut 'arrêt hors boucle' $n.Extent.StartLineNumber $n.Extent.Text }
}

# --- 17. Bouton ou événement qui utilise une variable locale de la fonction : elle n'existe plus quand on clique.
# --- 18. Script fabriqué (texte @"…"@) où une variable n'existe pas ici : $ oublié d'être protégé par `, il devient vide.
foreach ($m in Find-Noeud 'InvokeMemberExpressionAst') {
    if ("$($m.Member)" -notmatch '^add_' -or -not $m.Arguments -or $m.Arguments[0] -isnot [Management.Automation.Language.ScriptBlockExpressionAst]) { continue }
    $f = Get-Fonction $m; if (-not $f) { continue }
    $cle = "ev$($m.Extent.StartOffset)"; Read-Variables $cle $m.Arguments[0]; Read-Variables "f$($f.Extent.StartOffset)" $f
    # Définies par la fonction en dehors de cet événement.
    $locales = @{}
    foreach ($x in $f.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -or $n -is [Management.Automation.Language.ParameterAst] -or $n -is [Management.Automation.Language.ForEachStatementAst] }, $true)) {
        if ($x.Extent.StartOffset -ge $m.Arguments[0].Extent.StartOffset -and $x.Extent.EndOffset -le $m.Arguments[0].Extent.EndOffset) { continue }
        $v = switch ($x.GetType().Name) { 'ForEachStatementAst' { $x.Variable } 'ParameterAst' { $x.Name } default { $x.Left } }
        if ($v -is [Management.Automation.Language.VariableExpressionAst] -and $v.VariablePath.UserPath -notmatch ':') { $locales[$v.VariablePath.UserPath] = 1 }
    }
    foreach ($e in $lues[$cle].GetEnumerator()) { $v = $e.Key; if ($locales.ContainsKey($v) -and -not $definis[$cle].ContainsKey($v) -and -not $auScript.ContainsKey($v)) { Add-Defaut 'variable perdue au clic' $e.Value "$($f.Name) : `$$v" } }
}
foreach ($s in Find-Noeud 'ExpandableStringExpressionAst') {
    if ("$($s.StringConstantType)" -ne 'DoubleQuotedHereString') { continue }
    $f = Get-Fonction $s; $ici = @{}
    if ($f) { Read-Variables "f$($f.Extent.StartOffset)" $f; $ici = $definis["f$($f.Extent.StartOffset)"] }
    foreach ($ne in $s.NestedExpressions) {
        foreach ($v in $ne.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) {
            $u = $v.VariablePath.UserPath -replace '^script:', ''
            if ($u -notmatch $automatiques -and -not $ici.ContainsKey($u) -and -not $auScript.ContainsKey($u)) { Add-Defaut 'variable vide dans un script' $v.Extent.StartLineNumber "`$$u" }
        }
    }
}

# --- 21. Fonction qui n'est plus appelée nulle part (ni par son nom dans un texte) : code mort.
foreach ($f in Find-Noeud 'FunctionDefinitionAst') {
    if ([regex]::Matches($texte, "(?i)(?<![\w-])$([regex]::Escape($f.Name))(?![\w-])").Count -lt 2) { Add-Defaut 'fonction jamais appelée' $f.Extent.StartLineNumber $f.Name }
}

# --- 10. Fin de ligne abîmée (retour chariot seul) : décale les numéros de ligne et peut casser un texte.
if ($texte -match "`r(?!`n)") { Add-Defaut 'fin de ligne abîmée' 1 'retour chariot seul dans un module' }

foreach ($t in $trouves | Sort-Object Regle, Ligne) { '{0} · ligne {1} : {2}' -f $t.Regle, $t.Ligne, $t.Detail }
exit [int]($trouves.Count -gt 0)
