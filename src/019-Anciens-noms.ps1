#region Reprise des anciens noms
# Seul endroit du code qui cite l'ancien nom de l'outil. Au lancement, ce qu'il avait laissé sous ce nom (fichiers de la
# clé, dossier de travail, données de ProgramData, réglages du compte) est renommé au nom XPhare, une fois pour toutes :
# rien n'est écrasé (un élément déjà au nouveau nom est gardé), un lien n'est jamais suivi. Les icônes des raccourcis
# déjà posés sur les postes restent où elles sont (ProgramData et AppData\Local) : les raccourcis les citent.
# Le dossier administrateur est repris par la fenêtre administrateur ($AdminDirScript, module 031).
$LegacyName = 'XEFI'
# Anciens fichiers de l'outil restés sur une clé : signalés, jamais proposés comme scripts.
$LegacyToolFiles = @("$($LegacyName)_Utilitaires.ps1", "$($LegacyName)_Utilitaires.cmd", "$($LegacyName)_AnalyseRDS.ps1")
$LegacyNotes = New-Object System.Collections.Generic.List[string]

# Élément renommé (ou déplacé) si l'ancien existe, n'est pas un lien et que le nouveau n'existe pas encore.
function Move-LegacyItem([string]$Old, [string]$New) {
    if (-not (Test-Path -LiteralPath $Old) -or (Test-Path -LiteralPath $New)) { return }
    $item = Get-Item -LiteralPath $Old -Force -ErrorAction SilentlyContinue
    if (-not $item -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
    try {
        $parent = Split-Path -Parent $New
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force -ErrorAction Stop | Out-Null }
        Move-Item -LiteralPath $Old -Destination $New -ErrorAction Stop
        $LegacyNotes.Add("Ancien nom repris : $Old → $New")
    }
    catch { $LegacyNotes.Add("Ancien nom non repris ($Old) : $($_.Exception.Message)") }
}

# Valeurs d'une clé du compte copiées vers la nouvelle (si elle n'en a pas encore), puis l'ancienne arborescence supprimée.
function Move-LegacyRegistry([string]$From = "Software\$LegacyName", [string]$To = 'Software\XPhare') {
    $cu = [Microsoft.Win32.Registry]::CurrentUser
    $root = $cu.OpenSubKey($From)
    if (-not $root) { return }
    $root.Dispose()
    try {
        foreach ($pair in @(@("$From\XPhare", $To), @("$From\Utilitaires", "$To\Affichage"))) {
            $src = $cu.OpenSubKey($pair[0])
            if (-not $src) { continue }
            try {
                $dst = $cu.CreateSubKey($pair[1])
                try {
                    if (-not $dst.ValueCount) {
                        foreach ($n in $src.GetValueNames()) { $dst.SetValue($n, $src.GetValue($n, $null, 'DoNotExpandEnvironmentNames'), $src.GetValueKind($n)) }
                    }
                }
                finally { $dst.Dispose() }
            }
            finally { $src.Dispose() }
        }
        $cu.DeleteSubKeyTree($From, $false)
        $LegacyNotes.Add("Réglages du compte repris sous HKCU\$To")
    }
    catch { $LegacyNotes.Add("Réglages du compte non repris : $($_.Exception.Message)") }
}

# Fichiers écrits par l'outil à côté de lui (clé ou C:\Utilitaires).
function Move-LegacyKeyFiles([string]$Dir) {
    foreach ($n in 'Durees.csv', 'Demarrage.json', 'Session.json', 'Empreintes.csv', 'Catalogue.csv') {
        Move-LegacyItem (Join-Path $Dir "$($LegacyName)_$n") (Join-Path $Dir "XPhare_$n")
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Filter "$($LegacyName)_Solutions*.csv" -File -ErrorAction SilentlyContinue)) {
        Move-LegacyItem $f.FullName (Join-Path $Dir ('XPhare_' + $f.Name.Substring($LegacyName.Length + 1)))
    }
}

function Move-LegacyNames {
    Move-LegacyKeyFiles $RootPath
    Move-LegacyItem "C:\Temp\$LegacyName" 'C:\Temp\XPhare'
    $oldData = Join-Path $env:ProgramData $LegacyName
    foreach ($n in 'Reprise.json', 'Diagnostics.csv', 'Instantane.json', 'Intervention.csv', 'Durees.csv', 'Mesures.csv') {
        Move-LegacyItem (Join-Path $oldData $n) (Join-Path $env:ProgramData "XPhare\$n")
    }
    Move-LegacyRegistry
}
#endregion
