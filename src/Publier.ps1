<#
    Publier.ps1 : prépare une nouvelle version de XPhare à mettre en ligne sur GitHub.
      1. numéro de version : date du jour (puis .2, .3… pour une deuxième version le même jour), écrit dans 011-Version.ps1 ;
      2. construction de XPhare.ps1, puis signature par la clé de publication (certificat « CN=XPhare Publication » du
         magasin de ce compte, créé par Creer-cle-publication.ps1) : dernière ligne « # XPhare-Signature: … ».
         Sans cette clé, rien n'est publié (les postes refusent toute version non signée) ;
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
# Signature de l'éditeur : texte « XPhare|<version>|<SHA-256 du fichier sans sa ligne de signature> », RSA SHA-256.
$cle = @(Get-ChildItem Cert:\CurrentUser\My -ErrorAction SilentlyContinue | Where-Object { $_.Subject -eq 'CN=XPhare Publication' -and $_.HasPrivateKey })
$publique = [regex]::Match($nouveau, "(?m)^\`$UpdatePublicKey = '([^']*)'").Groups[1].Value
# Mode transitoire : ni clé ni clé publique (Creer-cle-publication.ps1 pas encore lancé) : version publiée non signée,
# acceptée par les postes tant qu'ils n'ont pas de clé publique. Une seule des deux présente : erreur, rien n'est publié.
$transitoire = -not $cle.Count -and -not $publique
$erreur = if ($transitoire) { '' }
          elseif ($cle.Count -ne 1) { "clé de publication absente ou en double ($($cle.Count)) : lancer Creer-cle-publication.ps1 -Restaurer" }
          elseif (-not $publique) { '011-Version.ps1 sans clé publique alors qu''une clé existe dans ce compte' }
          elseif ($cle[0].PublicKey.Key.ToXmlString($false) -ne $publique) { 'la clé de ce compte ne correspond pas à la clé publique de 011-Version.ps1' }
if ($erreur) {
    [IO.File]::WriteAllText($moduleVersion, $texte, (New-Object Text.UTF8Encoding $true))
    & (Join-Path $PSScriptRoot 'Construire.ps1') | Out-Null
    Write-Host "Signature impossible : $erreur. Version $actuelle gardée, rien n'est publié." -ForegroundColor Red; exit 4
}
$signe = -not $transitoire
if ($signe) {
    $octets = [IO.File]::ReadAllBytes($outil)
    $sha = [Security.Cryptography.SHA256]::Create()
    $empreinte = -join ($sha.ComputeHash($octets) | ForEach-Object { $_.ToString('X2') }); $sha.Dispose()
    $rsa = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cle[0])
    $signature = [Convert]::ToBase64String($rsa.SignData([Text.Encoding]::UTF8.GetBytes("XPhare|$version|$empreinte"), [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1))
    $rsa.Dispose()
    $ligne = [Text.Encoding]::ASCII.GetBytes("# XPhare-Signature: $signature`r`n")
    $f = [IO.File]::Open($outil, 'Append'); try { $f.Write($ligne, 0, $ligne.Length) } finally { $f.Dispose() }
}
else { Write-Host 'Version NON signée (mode transitoire : aucune clé de publication) : lancer Creer-cle-publication.ps1 pour rendre la signature obligatoire.' -ForegroundColor Yellow }
$manifeste = [ordered]@{
    version = $version
    fichier = 'XPhare.ps1'
    sha256  = (Get-FileHash -LiteralPath $outil -Algorithm SHA256).Hash
    date    = $Date.ToString('yyyy-MM-dd')
    signe   = $signe
    notes   = $Notes.Trim()
}
[IO.File]::WriteAllText((Join-Path $racine 'version.json'), ($manifeste | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
Write-Host ("Version {0} prête{1} : commit et push de XPhare.ps1, src et version.json pour la mettre en ligne." -f $version, $(if ($signe) { ' et signée' } else { ' (non signée)' })) -ForegroundColor Green
exit 0
