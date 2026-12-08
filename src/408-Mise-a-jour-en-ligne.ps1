#region Mise à jour en ligne (GitHub) : proposée en un clic au lancement, vérifiée au plus une fois par jour
# Le manifeste version.json (écrit par Publier.ps1) donne le numéro de la dernière version, le nom du fichier et son
# empreinte SHA-256. La nouvelle version n'est installée que si son empreinte est celle annoncée, si elle se lit sans
# erreur de syntaxe et, quand la version actuelle est signée, si elle est signée par le même éditeur.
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

# Signature exigée seulement si la version actuelle est signée : même éditeur (sujet du certificat), signature valide.
function Test-UpdateSignature([string]$New, [string]$Current) {
    $cur = Get-AuthenticodeSignature -LiteralPath $Current -ErrorAction SilentlyContinue
    if (-not $cur -or $cur.Status -ne 'Valid') { return '' }
    $sig = Get-AuthenticodeSignature -LiteralPath $New -ErrorAction SilentlyContinue
    if (-not $sig -or $sig.Status -ne 'Valid') { return "nouvelle version non signée ou signature invalide ($(if ($sig) { $sig.Status } else { 'illisible' }))" }
    if ($sig.SignerCertificate.Subject -ne $cur.SignerCertificate.Subject) { return "nouvelle version signée par un autre éditeur ($($sig.SignerCertificate.Subject))" }
    ''
}

# Fichier téléchargé accepté ou refusé, avec la raison (vide = accepté).
function Test-DownloadedTool([string]$Path, [string]$Sha256, [string]$Current) {
    if (-not (Test-Path -LiteralPath $Path)) { return 'fichier non téléchargé' }
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Sha256.ToUpperInvariant()) { return 'empreinte différente de celle annoncée' }
    $why = Test-ToolFileValid $Path
    if ($why) { return $why }
    Test-UpdateSignature $Path $Current
}

# Remplacement de l'outil par un fichier déjà vérifié : ancienne version en .bak, puis relance (panier coché repris).
function Install-ToolFile([string]$Verified, [string]$Origin) {
    $self = $ToolFile.FullName
    Copy-Item -LiteralPath $self -Destination "$self.bak" -Force -ErrorAction Stop
    Copy-Item -LiteralPath $Verified -Destination $self -Force -ErrorAction Stop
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
        $why = Test-DownloadedTool $tmp $Manifest.Sha256 $ToolFile.FullName
        if ($why) { throw "version $($Manifest.Version) refusée : $why" }
        Install-ToolFile $tmp "version $($Manifest.Version) téléchargée depuis $($Manifest.Url)"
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
