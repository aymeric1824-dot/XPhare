#region Mise à jour en ligne (GitHub) : proposée en un clic au lancement, vérifiée au plus une fois par jour
# Le manifeste version.json (écrit par Publier.ps1) donne le numéro de la dernière version, le nom du fichier et son
# empreinte SHA-256. La nouvelle version n'est installée que si elle porte la signature de l'éditeur (dernière ligne
# « # XPhare-Signature: … », vérifiée avec la clé publique $UpdatePublicKey), si son numéro signé est celui annoncé et
# plus récent, si son empreinte est celle annoncée et si elle se lit sans erreur de syntaxe. Le manifeste seul ne
# suffit jamais : qui modifie le dépôt ou le dossier commun ne peut pas faire installer une version non signée.
# Les octets sont lus une seule fois, vérifiés en mémoire puis écrits tels quels (pas de fichier relu entre-temps).
# L'ancienne version est gardée en .bak ; l'outil se relance avec le panier coché.
$UpdateCheckHours = 20
$UpdateTimeoutSec = 8
$UpdateDownloadTimeoutSec = 90
$UpdateNotesMax = 600

# -1, 0 ou 1 : numéros aaaa.mm.jj[.n] comparés nombre par nombre (2026.12.08 = 2026.12.08.0).
function Compare-ToolVersion([string]$A, [string]$B) {
    $pa = @($A -split '\.' | ForEach-Object { [int]$_ }); $pb = @($B -split '\.' | ForEach-Object { [int]$_ })
    for ($i = 0; $i -lt [Math]::Max($pa.Count, $pb.Count); $i++) {
        $x = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
        $y = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
        if ($x -ne $y) { return [Math]::Sign($x - $y) }
    }
    0
}

# Manifeste lu et contrôlé : rien n'est cru sur parole (numéro, empreinte, nom de fichier simple dans le même dossier).
function ConvertFrom-UpdateManifest([string]$Json, [string]$ManifestUrl) {
    $m = try { $Json | ConvertFrom-Json -ErrorAction Stop } catch { throw 'manifeste de mise à jour illisible' }
    $v = "$($m.version)"; $h = "$($m.sha256)"; $f = "$($m.fichier)"
    if ($v -notmatch '^\d{4}\.\d{2}\.\d{2}(\.\d{1,3})?$') { throw "numéro de version invalide dans le manifeste ($v)" }
    if ($h -notmatch '^[0-9A-Fa-f]{64}$') { throw 'empreinte SHA-256 invalide dans le manifeste' }
    if ($f -notmatch '^[\w.-]+\.ps1$') { throw "nom de fichier invalide dans le manifeste ($f)" }
    $notes = "$($m.notes)".Trim()
    if ($notes.Length -gt $UpdateNotesMax) { $notes = $notes.Substring(0, $UpdateNotesMax) + '…' }
    [pscustomobject]@{ Version = $v; Sha256 = $h.ToUpperInvariant(); Url = $ManifestUrl.Substring(0, $ManifestUrl.LastIndexOf('/') + 1) + $f; Notes = $notes }
}

# Texte d'une adresse (en arrière-plan : la fenêtre reste fluide). Erreur renvoyée en clair, jamais levée en silence.
function Get-OnlineText([string]$Url) {
    $r = @(Invoke-InBackground -Functions @() -Variables @{ U = $Url; T = $UpdateTimeoutSec } -Script {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $w = Invoke-WebRequest -Uri $U -UseBasicParsing -TimeoutSec $T -Headers @{ 'Cache-Control' = 'no-cache' } -ErrorAction Stop
            @{ Ok = $true; Text = [string]$w.Content }
        }
        catch { @{ Ok = $false; Text = $_.Exception.Message } }
    })
    if (-not $r.Count -or -not $r[0].Ok) { throw "manifeste injoignable ($(if ($r.Count) { $r[0].Text } else { 'aucune réponse' }))" }
    $r[0].Text
}

# Version plus récente que celle-ci, ou $null.
function Find-OnlineToolUpdate {
    if (-not $OnlineUpdateUrl) { return $null }
    $m = ConvertFrom-UpdateManifest (Get-OnlineText $OnlineUpdateUrl) $OnlineUpdateUrl
    if ((Compare-ToolVersion $m.Version $ReleaseVersion) -gt 0) { $m } else { $null }
}

$ToolSignatureMarker = "`r`n# XPhare-Signature: "

# Texte signé pour une version : nom, numéro et empreinte du fichier sans sa ligne de signature.
function Get-ToolSignedText([string]$Version, [string]$Sha256) { "XPhare|$Version|$($Sha256.ToUpperInvariant())" }

function Get-Sha256Hex([byte[]]$Bytes) {
    $h = [Security.Cryptography.SHA256]::Create()
    try { -join ($h.ComputeHash($Bytes) | ForEach-Object { $_.ToString('X2') }) } finally { $h.Dispose() }
}

# Signature de l'éditeur : @{ Ok; Why; Version } (Why vide = signature valide pour ce numéro de version).
function Test-ToolSignature([byte[]]$Bytes, [string]$PublicKeyXml = $UpdatePublicKey) {
    $no = { param($w) @{ Ok = $false; Why = $w; Version = '' } }
    if (-not $PublicKeyXml) { return & $no 'aucune clé de publication dans cette version de XPhare (mise à jour impossible : installer la nouvelle version à la main)' }
    $mark = [Text.Encoding]::ASCII.GetBytes($ToolSignatureMarker)
    # Dernière occurrence du repère : la signature est la dernière ligne du fichier.
    $at = -1
    for ($i = $Bytes.Length - $mark.Length; $i -ge [Math]::Max(0, $Bytes.Length - 2048); $i--) {
        $hit = $true
        for ($j = 0; $j -lt $mark.Length; $j++) { if ($Bytes[$i + $j] -ne $mark[$j]) { $hit = $false; break } }
        if ($hit) { $at = $i; break }
    }
    if ($at -lt 0) { return & $no 'version non signée par l''éditeur' }
    $body = New-Object byte[] ($at + 2)
    [Array]::Copy($Bytes, $body, $at + 2)
    $b64 = [Text.Encoding]::ASCII.GetString($Bytes, $at + $mark.Length, $Bytes.Length - $at - $mark.Length).Trim()
    $sig = try { [Convert]::FromBase64String($b64) } catch { return & $no 'signature illisible' }
    $m = [regex]::Match([Text.Encoding]::UTF8.GetString($body), "(?m)^\`$ReleaseVersion = '(\d{4}\.\d{2}\.\d{2}(?:\.\d{1,3})?)'")
    if (-not $m.Success) { return & $no 'numéro de version introuvable dans le fichier' }
    $v = $m.Groups[1].Value
    $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
    try {
        $rsa.FromXmlString($PublicKeyXml)
        $ok = $rsa.VerifyData([Text.Encoding]::UTF8.GetBytes((Get-ToolSignedText $v (Get-Sha256Hex $body))), 'SHA256', $sig)
    }
    catch { return & $no "signature non vérifiable ($($_.Exception.Message))" }
    finally { $rsa.Dispose() }
    if (-not $ok) { return & $no 'signature invalide (fichier modifié, ou signé par une autre clé que celle de l''éditeur)' }
    @{ Ok = $true; Why = ''; Version = $v }
}

# Nouvelle version acceptée ou refusée, avec la raison (vide = acceptée) : signée, plus récente que celle-ci, du numéro
# annoncé s'il y en a un, lisible ; empreinte du manifeste vérifiée s'il y en a une.
function Test-ToolUpdateBytes([byte[]]$Bytes, [string]$Sha256 = '', [string]$Version = '', [string]$PublicKeyXml = $UpdatePublicKey) {
    if (-not $Bytes -or -not $Bytes.Length) { return 'fichier vide ou non téléchargé' }
    if ($Sha256 -and (Get-Sha256Hex $Bytes) -ne $Sha256.ToUpperInvariant()) { return 'empreinte différente de celle annoncée' }
    $why = Test-ToolBytesValid $Bytes
    if ($why) { return $why }
    # Mode transitoire : version construite sans clé de publication (pas encore créée) : signature non exigée, mais
    # numéro, ancienneté, empreinte et lisibilité toujours contrôlés. Dès qu'une clé est intégrée, signature obligatoire.
    $s = if ($PublicKeyXml) { Test-ToolSignature $Bytes $PublicKeyXml }
         else {
             $m = [regex]::Match([Text.Encoding]::UTF8.GetString($Bytes), "(?m)^\`$ReleaseVersion = '(\d{4}\.\d{2}\.\d{2}(?:\.\d{1,3})?)'")
             if ($m.Success) { @{ Ok = $true; Why = ''; Version = $m.Groups[1].Value } } else { @{ Ok = $false; Why = 'numéro de version introuvable dans le fichier'; Version = '' } }
         }
    if (-not $s.Ok) { return $s.Why }
    if ($Version -and $s.Version -ne $Version) { return "numéro du fichier ($($s.Version)) différent de celui annoncé ($Version)" }
    if ((Compare-ToolVersion $s.Version $ReleaseVersion) -le 0) { return "version $($s.Version) pas plus récente que celle-ci ($ReleaseVersion)" }
    ''
}

# Remplacement de l'outil par des octets déjà vérifiés (écrits tels quels) : ancienne version en .bak, puis relance.
function Install-ToolBytes([byte[]]$Bytes, [string]$Origin) {
    $self = $ToolFile.FullName
    Copy-Item -LiteralPath $self -Destination "$self.bak" -Force -ErrorAction Stop
    Write-StateBytes $self $Bytes   # clé retirée ou coupure pendant l'écriture : l'outil actuel reste entier
    Write-Log "Outil mis à jour ($Origin) ; ancienne version : $self.bak"
    Write-Log 'Version modifiée : la valider de nouveau (Apparence > Valider cette version) si la vérification d''intégrité est utilisée.' 'WARN'
    Start-NewerCopy $self
}

function Update-ToolFromOnline($Manifest) {
    if ($script:Running -or $script:RunStarting) { Show-Toast 'Panier en cours : mettre à jour après sa fin' 'warn'; return }
    $tmp = Join-Path $env:TEMP ('XPhare_maj_{0}.ps1' -f [guid]::NewGuid().ToString('N'))
    try {
        $r = @(Invoke-InBackground -Functions @() -Variables @{ U = $Manifest.Url; F = $tmp; T = $UpdateDownloadTimeoutSec } -Script {
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $U -OutFile $F -UseBasicParsing -TimeoutSec $T -ErrorAction Stop
                ''
            }
            catch { $_.Exception.Message }
        })
        if ($r.Count -and $r[0]) { throw "téléchargement impossible ($($r[0]))" }
        if (-not (Test-Path -LiteralPath $tmp)) { throw 'fichier non téléchargé' }
        $bytes = [IO.File]::ReadAllBytes($tmp)
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        $why = Test-ToolUpdateBytes $bytes $Manifest.Sha256 $Manifest.Version
        if ($why) { throw "version $($Manifest.Version) refusée : $why" }
        Install-ToolBytes $bytes "version $($Manifest.Version)$(if ($UpdatePublicKey) { ' signée' }), téléchargée depuis $($Manifest.Url)"
    }
    catch {
        Write-Log "Mise à jour en ligne impossible : $($_.Exception.Message)" 'ERROR'
        [void](Show-XMessage "Mise à jour impossible :`n$($_.Exception.Message)`n`nLa version actuelle est gardée." 'XPhare · Mise à jour' 'OK' 'Warning')
    }
    finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

# Au lancement (au plus une fois toutes les $UpdateCheckHours heures) ou à la demande (menu Apparence).
function Invoke-OnlineUpdateCheck([switch]$Manual) {
    if ($SelfTest -or -not $ToolFile) { return }
    if (-not $OnlineUpdateUrl) { if ($Manual) { Show-Toast 'Mise à jour en ligne coupée (Réglage;MiseAJour;Non du catalogue)' 'info' }; return }
    $last = "$((Get-ItemProperty -LiteralPath $InterfaceKey -ErrorAction SilentlyContinue).MiseAJourVerifiee)"
    $lastDate = [datetime]::MinValue
    if (-not $Manual -and [datetime]::TryParse($last, [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind', [ref]$lastDate) -and
        ((Get-Date) - $lastDate).TotalHours -lt $UpdateCheckHours) { return }
    $m = try { Find-OnlineToolUpdate }
    catch {
        Write-Log "Mise à jour en ligne non vérifiée : $($_.Exception.Message)" 'WARN'
        if ($Manual) { Show-Toast 'Mise à jour non vérifiée (pas d''accès à GitHub ?) : voir le journal' 'warn' }
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $InterfaceKey)) { New-Item -Path $InterfaceKey -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty -LiteralPath $InterfaceKey -Name MiseAJourVerifiee -Value (Get-Date).ToString('o') -ErrorAction Stop
    }
    catch { Write-Log "Date de vérification des mises à jour non enregistrée : $($_.Exception.Message)" 'WARN' }
    if (-not $m) { Write-Log "XPhare est à jour (version $ReleaseVersion)."; if ($Manual) { Show-Toast "XPhare est à jour (version $ReleaseVersion)" }; return }
    Write-Log "Nouvelle version en ligne : $($m.Version) (version actuelle : $ReleaseVersion)." 'WARN'
    $notes = if ($m.Notes) { "`n`nNouveautés :`n$($m.Notes)" } else { '' }
    $ans = Show-XMessage ("Une nouvelle version de XPhare est disponible : {0} (vous avez la {1}).{2}`n`nL'installer maintenant ? Elle est vérifiée avant de remplacer celle-ci ; l'outil se relance avec le panier coché et l'ancienne version est gardée en .bak." -f $m.Version, $ReleaseVersion, $notes) 'XPhare · Mise à jour' 'YesNo' 'Question'
    if ($ans -eq 'Yes') { Update-ToolFromOnline $m }
}
#endregion
