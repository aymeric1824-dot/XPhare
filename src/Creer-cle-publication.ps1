<#
    Creer-cle-publication.ps1 : crée la clé qui signe les versions de XPhare (à lancer une seule fois, par l'éditeur).
      1. clé RSA 3072 bits dans un certificat « CN=XPhare Publication » (usage : signature de documents, pas de code) ;
      2. copie de secours XPhare-Publication.pfx, protégée par un mot de passe que vous tapez, dans le dossier choisi
         (une clé USB à garder à part) : sans elle, perdre ce PC empêche de publier ;
      3. clé remise dans le magasin de ce compte Windows en NON exportable (elle ne peut plus en sortir) ;
      4. clé publique écrite dans 011-Version.ps1 ($UpdatePublicKey) : les versions construites ensuite refusent toute
         mise à jour qui n'est pas signée par cette clé.

      Creer-cle-publication.ps1 -Secours E:\
      Creer-cle-publication.ps1 -Restaurer E:\XPhare-Publication.pfx   (nouveau PC : remet la clé depuis la copie)
#>
param([string]$Secours = '', [string]$Restaurer = '')
$ErrorActionPreference = 'Stop'
$Sujet = 'CN=XPhare Publication'
$ModuleVersion = Join-Path $PSScriptRoot '011-Version.ps1'

function Get-CleExistante { @(Get-ChildItem Cert:\CurrentUser\My | Where-Object Subject -eq $Sujet) }
function Read-MotDePasse([string]$Invite) { Read-Host -Prompt $Invite -AsSecureString }
function Get-ClePubliqueModule { [regex]::Match([IO.File]::ReadAllText($ModuleVersion, [Text.Encoding]::UTF8), "(?m)^\`$UpdatePublicKey = '([^']*)'").Groups[1].Value }

# La clé du magasin signe et sa signature se vérifie avec sa clé publique.
function Test-CleUtilisable($Cert) {
    $msg = [Text.Encoding]::UTF8.GetBytes('XPhare|essai')
    $rsa = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Cert)
    $sig = $rsa.SignData($msg, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $rsa.Dispose()
    $pub = New-Object Security.Cryptography.RSACryptoServiceProvider
    try { $pub.FromXmlString($Cert.PublicKey.Key.ToXmlString($false)); $pub.VerifyData($msg, 'SHA256', $sig) } finally { $pub.Dispose() }
}

if ($Restaurer) {
    if (Get-CleExistante) { Write-Host "Une clé « $Sujet » est déjà dans ce compte : rien n'est fait." -ForegroundColor Yellow; exit 1 }
    $mdp = Read-MotDePasse 'Mot de passe de la copie de secours'
    $c = Import-PfxCertificate -FilePath $Restaurer -CertStoreLocation Cert:\CurrentUser\My -Password $mdp
    if ($c.PublicKey.Key.ToXmlString($false) -ne (Get-ClePubliqueModule)) { Write-Host 'Clé restaurée, mais différente de la clé publique de 011-Version.ps1 : vérifier la copie.' -ForegroundColor Red; exit 2 }
    if (-not (Test-CleUtilisable $c)) { Write-Host 'Clé restaurée mais inutilisable pour signer.' -ForegroundColor Red; exit 2 }
    Write-Host 'Clé de publication restaurée (non exportable) : Publier.ps1 peut signer sur ce PC.' -ForegroundColor Green; exit 0
}

if (Get-CleExistante) { Write-Host "Une clé « $Sujet » existe déjà dans ce compte : rien n'est fait (une nouvelle clé rendrait les postes incapables de se mettre à jour)." -ForegroundColor Yellow; exit 1 }
if (Get-ClePubliqueModule) { Write-Host '011-Version.ps1 contient déjà une clé publique : utiliser -Restaurer avec la copie de secours.' -ForegroundColor Yellow; exit 1 }
if (-not $Secours) { $Secours = Read-Host 'Dossier de la copie de secours (une clé USB, ex. E:\)' }
if (-not (Test-Path -LiteralPath $Secours -PathType Container)) { Write-Host "Dossier introuvable : $Secours" -ForegroundColor Red; exit 2 }
$pfx = Join-Path $Secours 'XPhare-Publication.pfx'
if (Test-Path -LiteralPath $pfx) { Write-Host "$pfx existe déjà : rien n'est écrasé." -ForegroundColor Red; exit 2 }

$m1 = Read-MotDePasse 'Mot de passe de la copie de secours (à retenir : il sera demandé pour restaurer la clé)'
$m2 = Read-MotDePasse 'Le même mot de passe, encore une fois'
$t1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($m1))
$t2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($m2))
$pareil = $t1 -ceq $t2; $long = $t1.Length -ge 12; $t1 = $null; $t2 = $null
if (-not $pareil) { Write-Host 'Les deux mots de passe diffèrent : rien n''est créé.' -ForegroundColor Red; exit 2 }
if (-not $long) { Write-Host 'Mot de passe trop court (12 caractères au moins) : rien n''est créé.' -ForegroundColor Red; exit 2 }

# 1. Clé exportable le temps d'écrire la copie de secours.
$c = New-SelfSignedCertificate -Subject $Sujet -CertStoreLocation Cert:\CurrentUser\My -KeyAlgorithm RSA -KeyLength 3072 `
    -HashAlgorithm SHA256 -KeyExportPolicy Exportable -KeyUsage DigitalSignature -Type Custom -NotAfter (Get-Date).AddYears(30) `
    -Provider 'Microsoft Software Key Storage Provider' -TextExtension @('2.5.29.37={text}1.3.6.1.4.1.311.10.3.12')
try {
    # 2. Copie de secours protégée par le mot de passe, relue avant d'aller plus loin.
    Export-PfxCertificate -Cert $c -FilePath $pfx -Password $m1 | Out-Null
    $relue = New-Object Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList $pfx, $m1
    if ($relue.Thumbprint -ne $c.Thumbprint -or -not $relue.HasPrivateKey) { throw 'copie de secours illisible' }
}
catch {
    Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($c.Thumbprint)" -DeleteKey
    Remove-Item -LiteralPath $pfx -Force -ErrorAction SilentlyContinue
    Write-Host "Copie de secours impossible ($($_.Exception.Message)) : rien n'est gardé." -ForegroundColor Red; exit 3
}
$xml = $c.PublicKey.Key.ToXmlString($false)
# 3. Clé exportable retirée, remise depuis la copie en non exportable.
Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($c.Thumbprint)" -DeleteKey
$c = Import-PfxCertificate -FilePath $pfx -CertStoreLocation Cert:\CurrentUser\My -Password $m1
if (-not (Test-CleUtilisable $c)) { Write-Host "Clé remise mais inutilisable : la copie $pfx reste valable, relancer avec -Restaurer." -ForegroundColor Red; exit 3 }

# 4. Clé publique dans 011-Version.ps1.
$texte = [IO.File]::ReadAllText($ModuleVersion, [Text.Encoding]::UTF8)
$texte = [regex]::Replace($texte, "(?m)^\`$UpdatePublicKey = '[^']*'", "`$UpdatePublicKey = '$xml'")
[IO.File]::WriteAllText($ModuleVersion, $texte, (New-Object Text.UTF8Encoding $true))
Write-Host "Clé de publication créée (non exportable dans ce compte), copie de secours : $pfx" -ForegroundColor Green
Write-Host 'Garder cette clé USB et son mot de passe à part. Publier.ps1 signe désormais chaque version.' -ForegroundColor Green
exit 0
