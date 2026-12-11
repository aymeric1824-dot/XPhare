<#
    Construire.ps1 : assemble les modules de ce dossier (NNN-Nom.ps1, dans l'ordre des numéros)
    en un seul fichier ..\XPhare.ps1, celui qu'on distribue.

    On modifie les modules ici, jamais XPhare.ps1 directement : il est réécrit à chaque construction.
      Construire.cmd            : assemble, vérifie la syntaxe et le code (Controler.ps1), écrit XPhare.ps1
      Construire.ps1 -Verifier  : dit seulement si XPhare.ps1 est à jour (code de sortie 1 sinon)

    Signature : si un certificat de signature de code valide est dans le magasin de l'utilisateur (un seul, ou celui
    dont l'empreinte est dans la variable d'environnement XPHARE_CERT), XPhare.ps1 est signé et horodaté. La signature
    n'empêche pas -Verifier de reconnaître un fichier à jour. -SansSignature pour ne pas signer.

    Le fichier produit est en UTF-8 avec BOM et fins de ligne CRLF (obligatoire pour Windows PowerShell 5.1).
#>
param([switch]$Verifier, [switch]$SansSignature, [string]$Sortie = (Join-Path (Split-Path $PSScriptRoot) 'XPhare.ps1'))
$ServeurHorodatage = 'http://timestamp.digicert.com'

# Certificat de signature de code utilisable (valide, avec sa clé privée), ou $null.
function Get-CertificatSignature {
    $certs = @(Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert -ErrorAction SilentlyContinue | Where-Object { $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date) })
    if ($env:XPHARE_CERT) { $certs = @($certs | Where-Object Thumbprint -eq $env:XPHARE_CERT.Trim()) }
    if ($certs.Count -gt 1) { Write-Host 'Plusieurs certificats de signature : choisir avec XPHARE_CERT=<empreinte>. Non signé.' -ForegroundColor Yellow; return $null }
    if ($certs.Count) { $certs[0] } else { $null }
}

# Signature Authenticode ajoutée en fin de fichier : retirée pour comparer avec les modules.
# Signature de l'éditeur (dernière ligne « # XPhare-Signature: … », ajoutée par Publier.ps1) : retirée aussi.
function Remove-BlocSignature([string]$Texte) {
    $Texte = $Texte -replace '\r\n# XPhare-Signature: [A-Za-z0-9+/=]+\r\n$', "`r`n"
    $Texte -replace '(?s)\r\n# SIG # Begin signature block\r\n.*# SIG # End signature block\r\n$', "`r`n"
}

$modules = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File | Where-Object Name -match '^\d{3}-' | Sort-Object Name)
if (-not $modules) { Write-Host 'Aucun module NNN-Nom.ps1 trouvé.' -ForegroundColor Red; exit 2 }

$sb = New-Object Text.StringBuilder
$debuts = @{}
$ligne = 1
foreach ($m in $modules) {
    $t = [IO.File]::ReadAllText($m.FullName, [Text.Encoding]::UTF8)
    if ($t.Length -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
    $t = $t -replace '\r?\n', "`r`n"
    if ($t.Length -and -not $t.EndsWith("`r`n")) { $t += "`r`n" }
    $debuts[$m.Name] = $ligne
    $ligne += ([regex]::Matches($t, "`r`n")).Count
    [void]$sb.Append($t)
}
$texte = $sb.ToString()

$err = $null; $tok = $null
[void][Management.Automation.Language.Parser]::ParseInput($texte, [ref]$tok, [ref]$err)
if ($err) {
    Write-Host "$($err.Count) erreur(s) de syntaxe : XPhare.ps1 n'est pas écrit." -ForegroundColor Red
    foreach ($e in $err | Select-Object -First 10) {
        $l = $e.Extent.StartLineNumber
        $m = $modules | Where-Object { $debuts[$_.Name] -le $l } | Select-Object -Last 1
        Write-Host ("  {0} ligne {1} : {2}" -f $m.Name, ($l - $debuts[$m.Name] + 1), $e.Message)
    }
    exit 2
}

$utf8Bom = New-Object Text.UTF8Encoding $true
if ($Verifier) {
    $actuel = if (Test-Path -LiteralPath $Sortie) { Remove-BlocSignature ([IO.File]::ReadAllText($Sortie, [Text.Encoding]::UTF8).TrimStart([char]0xFEFF)) } else { '' }
    if ($actuel -ceq $texte) { Write-Host 'XPhare.ps1 est à jour avec les modules.'; exit 0 }
    Write-Host 'XPhare.ps1 ne correspond pas aux modules : lancer Construire.cmd.' -ForegroundColor Yellow; exit 1
}
# Contrôle du code (Controler.ps1) : un défaut déjà rencontré qui revient bloque la construction.
$essai = Join-Path ([IO.Path]::GetTempPath()) ('XPhare_controle_{0}.ps1' -f [guid]::NewGuid().ToString('N'))
try {
    [IO.File]::WriteAllText($essai, $texte, $utf8Bom)
    $defauts = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Controler.ps1') $essai)
    $codeControle = $LASTEXITCODE
}
finally { Remove-Item -LiteralPath $essai -Force -ErrorAction SilentlyContinue }
if ($codeControle -ne 0) {
    Write-Host "Contrôle du code : $($defauts.Count) défaut(s), XPhare.ps1 n'est pas écrit." -ForegroundColor Red
    foreach ($d in $defauts) {
        $l = if ($d -match '· ligne (\d+) :') { [int]$Matches[1] } else { 1 }
        $m = $modules | Where-Object { $debuts[$_.Name] -le $l } | Select-Object -Last 1
        Write-Host ("  {0} ligne {1} : {2}" -f $m.Name, ($l - $debuts[$m.Name] + 1), $d)
    }
    exit 2
}
Write-Host 'Contrôle du code : aucun défaut.' -ForegroundColor Green
[IO.File]::WriteAllText($Sortie, $texte, $utf8Bom)
Write-Host ("XPhare.ps1 construit : {0} modules, {1} lignes." -f $modules.Count, ($ligne - 1)) -ForegroundColor Green
$cert = if ($SansSignature) { $null } else { Get-CertificatSignature }
if ($cert) {
    $sig = Set-AuthenticodeSignature -FilePath $Sortie -Certificate $cert -HashAlgorithm SHA256 -TimestampServer $ServeurHorodatage -ErrorAction SilentlyContinue
    if ($sig -and $sig.Status -eq 'Valid') { Write-Host "Signé : $($cert.Subject)" -ForegroundColor Green }
    else { Write-Host "Signature impossible : $(if ($sig) { $sig.StatusMessage } else { 'erreur inconnue' })" -ForegroundColor Red; exit 3 }
}
exit 0
