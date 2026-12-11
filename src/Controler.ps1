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

# --- 10. Fin de ligne abîmée (retour chariot seul) : décale les numéros de ligne et peut casser un texte.
if ($texte -match "`r(?!`n)") { Add-Defaut 'fin de ligne abîmée' 1 'retour chariot seul dans un module' }

foreach ($t in $trouves | Sort-Object Regle, Ligne) { '{0} · ligne {1} : {2}' -f $t.Regle, $t.Ligne, $t.Detail }
exit [int]($trouves.Count -gt 0)
