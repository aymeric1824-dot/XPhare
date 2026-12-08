<#
    Publier.ps1 : prépare une nouvelle version de XPhare à mettre en ligne sur GitHub.
      1. numéro de version : date du jour (puis .2, .3… pour une deuxième version le même jour), écrit dans 011-Version.ps1 ;
      2. construction de XPhare.ps1 (signé si un certificat de signature de code est présent, voir Construire.ps1) ;
      3. ..\version.json : numéro, nom du fichier, empreinte SHA-256, date et nouveautés.
    Il reste à faire le commit et le push : les postes se voient proposer la mise à jour dès que version.json est en ligne.

      Publier.ps1 -Notes "Rapport avant/après ; audit ANSSI"
#>
param([string]$Notes = '', [datetime]$Date = (Get-Date))

$racine = Split-Path $PSScriptRoot
$moduleVersion = Join-Path $PSScriptRoot '011-Version.ps1'
$texte = [IO.File]::ReadAllText($moduleVersion, [Text.Encoding]::UTF8)
$m = [regex]::Match($texte, "(?m)^\`$ReleaseVersion = '([\d.]+)'")
if (-not $m.Success) { Write-Host '011-Version.ps1 : ligne $ReleaseVersion introuvable.' -ForegroundColor Red; exit 2 }
$jour = '{0:yyyy.MM.dd}' -f $Date
$actuelle = $m.Groups[1].Value
$version = if ($actuelle -eq $jour) { "$jour.2" } elseif ($actuelle -like "$jour.*") { "$jour.$([int]($actuelle.Split('.')[3]) + 1)" } else { $jour }

$nouveau = $texte.Remove($m.Groups[1].Index, $m.Groups[1].Length).Insert($m.Groups[1].Index, $version)
[IO.File]::WriteAllText($moduleVersion, $nouveau, (New-Object Text.UTF8Encoding $true))

& (Join-Path $PSScriptRoot 'Construire.ps1')
if ($LASTEXITCODE) {
    [IO.File]::WriteAllText($moduleVersion, $texte, (New-Object Text.UTF8Encoding $true))
    Write-Host "Construction en échec : version $actuelle gardée, rien n'est publié." -ForegroundColor Red; exit $LASTEXITCODE
}
$outil = Join-Path $racine 'XPhare.ps1'
$signe = (Get-AuthenticodeSignature -LiteralPath $outil).Status -eq 'Valid'
$manifeste = [ordered]@{
    version = $version
    fichier = 'XPhare.ps1'
    sha256  = (Get-FileHash -LiteralPath $outil -Algorithm SHA256).Hash
    date    = $Date.ToString('yyyy-MM-dd')
    signe   = $signe
    notes   = $Notes.Trim()
}
[IO.File]::WriteAllText((Join-Path $racine 'version.json'), ($manifeste | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
Write-Host ("Version {0} prête{1} : commit et push de XPhare.ps1, src et version.json pour la mettre en ligne." -f $version, $(if ($signe) { ' (signée)' } else { ' (non signée)' })) -ForegroundColor Green
exit 0
