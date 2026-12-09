#region Liens avec les outils du métier : GLPI (API REST), prise en main à distance, listes de logiciels
# --- Secrets sur la clé : chiffrés par une phrase secrète (AES-256, clé maîtresse dérivée par PBKDF2-SHA256, puis clés
# de chiffrement et d'intégrité séparées par HMAC, intégrité HMAC-SHA256).
# Rien n'est écrit en clair, ni sur la clé ni sur le poste du client ; la phrase n'est jamais enregistrée.
$SecretKdfRounds = 600000
function Get-SecretKeys([string]$Passphrase, [byte[]]$Salt) {
    $kdf = New-Object Security.Cryptography.Rfc2898DeriveBytes($Passphrase, $Salt, $SecretKdfRounds, [Security.Cryptography.HashAlgorithmName]::SHA256)
    $master = $kdf.GetBytes(32)
    $h = New-Object Security.Cryptography.HMACSHA256 (, $master)
    @{ Aes = $h.ComputeHash([Text.Encoding]::ASCII.GetBytes('XPhare chiffrement')); Mac = $h.ComputeHash([Text.Encoding]::ASCII.GetBytes('XPhare integrite')) }
}
function Protect-TextWithPassphrase([string]$Text, [string]$Passphrase) {
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $salt = New-Object byte[] 16; $rng.GetBytes($salt)
    $keys = Get-SecretKeys $Passphrase $salt; $macKey = $keys.Mac
    $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $keys.Aes; $aes.GenerateIV()
    $plain = [Text.Encoding]::UTF8.GetBytes($Text)
    $cipher = $aes.CreateEncryptor().TransformFinalBlock($plain, 0, $plain.Length)
    $body = [byte[]](@($salt) + @($aes.IV) + @($cipher))
    $mac = (New-Object Security.Cryptography.HMACSHA256 (, $macKey)).ComputeHash($body)
    'XP2:' + [Convert]::ToBase64String([byte[]](@($mac) + @($body)))
}
function Unprotect-TextWithPassphrase([string]$Data, [string]$Passphrase) {
    if ($Data -notmatch '^XP2:') { throw 'fichier de secrets illisible' }
    $all = [Convert]::FromBase64String($Data.Substring(4))
    if ($all.Length -lt 80) { throw 'fichier de secrets abîmé' }
    $mac = $all[0..31]; $body = [byte[]]$all[32..($all.Length - 1)]
    $salt = [byte[]]$body[0..15]; $iv = [byte[]]$body[16..31]; $cipher = [byte[]]$body[32..($body.Length - 1)]
    $keys = Get-SecretKeys $Passphrase $salt; $aesKey = $keys.Aes; $macKey = $keys.Mac
    $check = (New-Object Security.Cryptography.HMACSHA256 (, $macKey)).ComputeHash($body)
    $diff = 0; for ($i = 0; $i -lt 32; $i++) { $diff = $diff -bor ($check[$i] -bxor $mac[$i]) }
    if ($diff) { throw 'phrase secrète incorrecte (ou fichier modifié)' }
    $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $aesKey; $aes.IV = $iv
    [Text.Encoding]::UTF8.GetString($aes.CreateDecryptor().TransformFinalBlock($cipher, 0, $cipher.Length))
}

# Saisie masquée (jetons, phrase secrète) : jamais affichée, jamais écrite dans le journal.
function Read-SecretInput([string]$Prompt, [string]$Title) {
    if ($SelfTest) { Write-Log "Test automatique : saisie secrète « $Title » laissée vide."; return '' }
    $dlg = New-Xaml @"
<Window XMLNS Title="$(ConvertTo-XmlText $Title)" Width="500" SizeToContent="Height" WindowStyle="None" ResizeMode="NoResize"
        Background="#0E0E10" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Foreground="#F4F4F6" FontFamily="Arial">
  <WindowChrome.WindowChrome><WindowChrome CaptionHeight="0" ResizeBorderThickness="0" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/></WindowChrome.WindowChrome>
  <Border Background="#0E0E10" BorderThickness="1" BorderBrush="#3A3A42" Padding="26,20,26,20">
    <StackPanel>
      <TextBlock Text="$(ConvertTo-XmlText ($Title -replace '^XPhare\s*·?\s*', ''))" FontSize="20" FontWeight="Bold"/>
      <TextBlock Name="Prompt" FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,12" TextWrapping="Wrap"/>
      <PasswordBox Name="Value" FontFamily="Consolas" FontSize="14" Background="#17171B" Foreground="#F4F4F6" BorderBrush="#3A3A42" Padding="6,5"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,20,0,0">
        <Button Name="Cancel" Style="{DynamicResource XGhost}" Margin="0,0,10,0" IsCancel="True"><TextBlock Text="ANNULER"/></Button>
        <Button Name="Ok" Style="{DynamicResource XPrimary}" IsDefault="True"><TextBlock Text="VALIDER"/></Button>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.Owner = $Window
    $dlg.FindName('Prompt').Text = $Prompt
    $dlg.FindName('Ok').Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $w.Tag = 'ok'; $w.Close() })
    $dlg.Add_ContentRendered({ param($s) [void]$s.FindName('Value').Focus() })
    [void]$dlg.ShowDialog()
    if ($dlg.Tag -eq 'ok') { $dlg.FindName('Value').Password } else { $null }
}

# --- GLPI : la fiche de l'intervention ajoutée en suivi du ticket, le rapport (PDF) en document joint.
# Adresse dans le catalogue (Réglage;GLPI;https://glpi.client.fr). Jetons (application + utilisateur, profil GLPI du
# technicien) demandés une fois, gardés pour la séance, et sur la clé seulement chiffrés (XPhare_GLPI.dat).
$GlpiSecretFile = Join-Path $RootPath 'XPhare_GLPI.dat'
$GlpiTimeoutSec = 60
$script:GlpiTokens = $null
$script:GlpiConfirmedHost = ''

function Get-GlpiApiBase([string]$Url) {
    $uri = $null
    if (-not [Uri]::TryCreate($Url.Trim(), 'Absolute', [ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment) { throw "adresse GLPI refusée ($Url) : https://serveur/chemin attendu" }
    $u = $uri.GetLeftPart('Path').TrimEnd('/')
    if ($u -notmatch '/apirest\.php$') { $u += '/apirest.php' }
    $u
}

function ConvertTo-GlpiFollowupHtml([string]$Text) {
    ((("$Text" -split '\r?\n') | ForEach-Object { [Net.WebUtility]::HtmlEncode($_) }) -join '<br>')
}

# Jetons de la séance : fichier chiffré de la clé (phrase secrète), sinon saisis puis proposés à l'enregistrement.
function Get-GlpiTokens {
    if ($script:GlpiTokens) { return $script:GlpiTokens }
    if (Test-Path -LiteralPath $GlpiSecretFile) {
        $pass = Read-SecretInput 'Phrase secrète qui protège les jetons GLPI enregistrés sur la clé.' 'XPhare · GLPI'
        if (-not $pass) { return $null }
        try {
            $t = Unprotect-TextWithPassphrase ([IO.File]::ReadAllText($GlpiSecretFile)) $pass | ConvertFrom-Json
            $script:GlpiTokens = @{ App = "$($t.App)"; User = "$($t.User)" }
            return $script:GlpiTokens
        }
        catch { Show-Toast "Jetons GLPI non lus : $($_.Exception.Message)" 'err'; return $null }
    }
    $app = Read-SecretInput 'Jeton d''application de l''API (GLPI : Configuration > Générale > API > client de l''API).' 'XPhare · GLPI · jeton d''application'
    if (-not $app) { return $null }
    $user = Read-SecretInput 'Votre jeton d''utilisateur (GLPI : Mes préférences > Jeton d''API distant).' 'XPhare · GLPI · jeton personnel'
    if (-not $user) { return $null }
    $script:GlpiTokens = @{ App = $app.Trim(); User = $user.Trim() }
    $pass = Read-SecretInput 'Pour ne plus les saisir, choisir une phrase secrète (12 caractères au moins) : les jetons seront enregistrés chiffrés sur la clé. Annuler : gardés seulement pour cette séance.' 'XPhare · GLPI · enregistrer'
    if ($pass -and $pass.Length -ge 12) {
        try { [IO.File]::WriteAllText($GlpiSecretFile, (Protect-TextWithPassphrase (@{ App = $script:GlpiTokens.App; User = $script:GlpiTokens.User } | ConvertTo-Json -Compress) $pass)); Write-Log "Jetons GLPI enregistrés chiffrés : $GlpiSecretFile" }
        catch { Write-Log "Jetons GLPI non enregistrés : $($_.Exception.Message)" 'WARN' }
    }
    elseif ($pass) { Show-Toast 'Phrase trop courte : jetons gardés pour cette séance seulement' 'warn' }
    $script:GlpiTokens
}

# Envoi (en arrière-plan) : session, suivi, document joint au ticket, fin de session. Renvoie @{ Ok; Error; Document }.
function Send-GlpiReport([string]$ApiBase, $Tokens, [int]$TicketId, [string]$ContentHtml, [string]$File, [int]$TimeoutSec = $GlpiTimeoutSec) {
    $r = @(Invoke-InBackground -Functions @() -Variables @{ Base = $ApiBase; App = $Tokens.App; User = $Tokens.User; Id = $TicketId; Html = $ContentHtml; F = $File; T = $TimeoutSec } -Script {
        $step = 'connexion'
        try {
            Add-Type -AssemblyName System.Net.Http
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            [Net.ServicePointManager]::Expect100Continue = $false
            $handler = New-Object Net.Http.HttpClientHandler
            $handler.AllowAutoRedirect = $false   # jamais de jetons renvoyés vers un autre serveur
            $c = New-Object Net.Http.HttpClient ($handler)
            $c.Timeout = [TimeSpan]::FromSeconds($T)
            [void]$c.DefaultRequestHeaders.TryAddWithoutValidation('App-Token', $App)
            $send = { param($method, $path, $content)
                $req = New-Object Net.Http.HttpRequestMessage ([Net.Http.HttpMethod]$method), "$Base/$path"
                if ($content) { $req.Content = $content }
                $resp = $c.SendAsync($req).GetAwaiter().GetResult()
                $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                if (-not $resp.IsSuccessStatusCode) { throw "HTTP $([int]$resp.StatusCode) : $($body.Substring(0, [Math]::Min(200, $body.Length)))" }
                if ($body) { $body | ConvertFrom-Json } }
            $json = { param($o) New-Object Net.Http.StringContent (($o | ConvertTo-Json -Depth 5 -Compress), [Text.Encoding]::UTF8, 'application/json') }
            $init = New-Object Net.Http.HttpRequestMessage ([Net.Http.HttpMethod]'GET'), "$Base/initSession"
            [void]$init.Headers.TryAddWithoutValidation('Authorization', "user_token $User")
            $ir = $c.SendAsync($init).GetAwaiter().GetResult()
            $ib = $ir.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if (-not $ir.IsSuccessStatusCode) { throw "HTTP $([int]$ir.StatusCode) : $($ib.Substring(0, [Math]::Min(200, $ib.Length)))" }
            $session = ($ib | ConvertFrom-Json).session_token
            if (-not $session) { throw 'pas de jeton de session renvoyé' }
            [void]$c.DefaultRequestHeaders.TryAddWithoutValidation('Session-Token', $session)
            try {
                $step = 'suivi du ticket'
                [void](& $send 'POST' 'ITILFollowup' (& $json @{ input = @{ itemtype = 'Ticket'; items_id = $Id; content = $Html; is_private = 0 } }))
                $doc = $null
                if ($F -and (Test-Path -LiteralPath $F)) {
                    $step = 'document joint'
                    $leaf = Split-Path -Leaf $F
                    $mp = New-Object Net.Http.MultipartFormDataContent
                    $mp.Add((New-Object Net.Http.StringContent ((@{ input = @{ name = $leaf; _filename = @($leaf) } } | ConvertTo-Json -Depth 5 -Compress), [Text.Encoding]::UTF8, 'application/json')), 'uploadManifest')
                    $fc = New-Object Net.Http.ByteArrayContent (, [IO.File]::ReadAllBytes($F))
                    $fc.Headers.ContentType = New-Object Net.Http.Headers.MediaTypeHeaderValue $(if ($leaf -match '\.pdf$') { 'application/pdf' } else { 'text/html' })
                    $mp.Add($fc, 'filename[0]', $leaf)
                    $d = & $send 'POST' 'Document' $mp
                    $doc = $d.id
                    if (-not $doc) { throw 'document non créé' }
                    $step = 'lien du document au ticket'
                    [void](& $send 'POST' 'Document_Item' (& $json @{ input = @{ documents_id = $doc; itemtype = 'Ticket'; items_id = $Id } }))
                }
                @{ Ok = $true; Error = ''; Document = $doc }
            }
            finally { try { [void](& $send 'GET' 'killSession' $null) } catch { } }
        }
        catch { @{ Ok = $false; Error = "$step : $($_.Exception.Message)"; Document = $null } }
    })
    if ($r.Count) { $r[-1] } else { @{ Ok = $false; Error = 'aucune réponse'; Document = $null } }
}

function Invoke-GlpiSend {
    if (-not $script:GlpiUrl) { Show-Toast 'Adresse de GLPI : ligne Réglage;GLPI;https://… du catalogue' 'info'; return }
    if (-not $script:DiagResults.Count) { Show-Toast 'Lancer au moins une analyse avant d''envoyer le rapport' 'info'; return }
    if ("$($script:TicketNumber)" -notmatch '^\d+$') { Set-TicketNumber }
    if ("$($script:TicketNumber)" -notmatch '^\d+$') { Show-Toast 'N° de ticket GLPI (chiffres seulement) nécessaire' 'warn'; return }
    try { $api = Get-GlpiApiBase $script:GlpiUrl } catch { Show-Toast "$($_.Exception.Message)" 'err'; return }
    if ($script:GlpiConfirmedHost -ne ([Uri]$api).Host) {
        if ((Show-XMessage "Le rapport et vos jetons GLPI vont être envoyés au serveur :`n`n    $(([Uri]$api).Host)`n`nC'est bien le GLPI de ce client ?" 'XPhare · GLPI' 'YesNo' 'Question') -ne 'Yes') { return }
        $script:GlpiConfirmedHost = ([Uri]$api).Host
    }
    $tokens = Get-GlpiTokens
    if (-not $tokens) { return }
    $file = Export-DiagReport -NoOpen
    if (-not $file) { return }
    $pdf = [IO.Path]::ChangeExtension($file, '.pdf')
    $attach = if (Test-Path -LiteralPath $pdf) { $pdf } else { $file }
    $body = (Get-ReportMailParts).Body
    $StatusText.Text = 'Envoi dans GLPI…'
    try { $res = Send-GlpiReport $api $tokens ([int]$script:TicketNumber) (ConvertTo-GlpiFollowupHtml $body) $attach }
    finally { $StatusText.Text = '' }
    if ($res.Ok) {
        Write-Log "GLPI : suivi et rapport ajoutés au ticket $($script:TicketNumber) ($($script:GlpiUrl))"
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "GLPI : rapport joint au ticket $($script:TicketNumber)" }) 'Envoyé' $false
        Show-Toast "Rapport ajouté au ticket GLPI n° $($script:TicketNumber)"
    }
    else {
        Write-Log "GLPI : envoi impossible ($($res.Error))" 'ERROR'
        if ($res.Error -match 'HTTP 401') { $script:GlpiTokens = $null }
        [void](Show-XMessage "Envoi dans GLPI impossible :`n$($res.Error)`n`nLe rapport reste disponible :`n$attach" 'XPhare · GLPI' 'OK' 'Warning')
    }
}

# --- Prise en main à distance : l'outil réglé dans le catalogue (Réglage;PriseEnMain;chemin de l'exécutable, relatif
# au dossier de l'outil ou absolu), sinon l'Assistance rapide de Windows.
function Get-RemoteToolCommand([string]$Setting, [string]$Root) {
    if (-not $Setting) {
        $qa = Join-Path $env:SystemRoot 'System32\quickassist.exe'
        if (Test-Path -LiteralPath $qa) { return @{ File = $qa; Label = 'Assistance rapide de Windows' } }
        return @{ File = 'ms-quick-assist:'; Label = 'Assistance rapide de Windows' }
    }
    if ($Setting -match '^\\\\|^//') { throw "prise en main : chemin réseau refusé ($Setting)" }
    $path = [IO.Path]::GetFullPath($(if ([IO.Path]::IsPathRooted($Setting)) { $Setting } else { Join-Path $Root $Setting }))
    if ($path -notmatch '\.exe$') { throw "prise en main : un fichier .exe est attendu ($Setting)" }
    $allowed = @(([IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'), $env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }
    if (-not @($allowed | Where-Object { $path.StartsWith($_.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) }).Count) { throw "prise en main : $path n'est ni dans le dossier de l'outil ni dans Program Files" }
    if (-not (Test-Path -LiteralPath $path)) { throw "prise en main : $path introuvable" }
    @{ File = $path; Label = [IO.Path]::GetFileNameWithoutExtension($path) }
}

function Start-RemoteSupport {
    try {
        $cmd = Get-RemoteToolCommand $script:RemoteToolSetting $RootPath
        if ($cmd.File -match '\.exe$') {
            $sig = Get-AuthenticodeSignature -LiteralPath $cmd.File
            if ($sig.Status -ne 'Valid') { throw "$($cmd.File) n'a pas de signature valide ($($sig.Status)) : non lancé" }
            # Outil choisi par le catalogue : éditeur montré et accord demandé une fois par séance (un catalogue modifié
            # ne fait pas lancer un autre programme signé sans que le technicien le voie).
            if ($script:RemoteToolSetting) {
                if (-not $script:RemoteToolOk) { $script:RemoteToolOk = @{} }
                $key = "$($cmd.File)|$($sig.SignerCertificate.Thumbprint)"
                if (-not $script:RemoteToolOk.ContainsKey($key)) {
                    $who = $sig.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
                    if ((Show-XMessage "Lancer l'outil de prise en main réglé dans le catalogue ?`n`n$($cmd.File)`nSigné par : $who`n`nNe le lancer que si c'est bien l'outil de votre équipe." 'XPhare · Prise en main' 'YesNo' 'Question') -ne 'Yes') { Write-Log "Prise en main à distance : $($cmd.File) ($who) non lancé par le technicien." 'WARN'; return }
                    $script:RemoteToolOk[$key] = $true
                }
            }
        }
        Start-Process -FilePath $cmd.File -ErrorAction Stop
        Write-Log "Prise en main à distance : $($cmd.Label) lancé ($($cmd.File))"
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Prise en main à distance ($($cmd.Label))" }) 'Lancée' $false
        Show-Toast "$($cmd.Label) lancé" 'info'
    }
    catch { Write-Log "Prise en main à distance impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Prise en main à distance impossible (voir le journal)' 'err' }
}

# --- Listes de logiciels : un panier enregistré sous un nom (dossier Listes de l'outil), rechargé sur un autre poste
# ou chez un autre client ; partageable en copiant le fichier.
$BasketListDir = Join-Path $RootPath 'Listes'
$BasketListNameMax = 60

function ConvertTo-SafeFileName([string]$Name) {
    $n = ($Name -replace '[\\/:*?"<>|\x00-\x1f]', ' ' -replace '\s+', ' ').Trim().TrimEnd('.')
    if ($n.Length -gt $BasketListNameMax) { $n = $n.Substring(0, $BasketListNameMax).Trim() }
    $n
}

function Read-BasketListFile([string]$Path) {
    $s = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    $keys = @($s.Items | Where-Object { "$_" -match '^[A-Za-z]+\|.+' } | ForEach-Object { "$_" })
    if (-not $keys.Count) { throw 'liste vide ou illisible' }
    $keys
}

function Export-BasketList {
    $queue = Get-Queue
    if (-not $queue.Count) { Show-Toast 'Le panier est vide' 'warn'; return }
    $name = ConvertTo-SafeFileName (Show-XInput "Nom de la liste ($($queue.Count) élément(s)), par exemple « Comptabilité » ou « Client Dupont » :" 'XPhare · Enregistrer une liste')
    if (-not $name) { return }
    $file = Join-Path $BasketListDir "$name.json"
    try {
        New-Item -ItemType Directory -Path $BasketListDir -Force -ErrorAction Stop | Out-Null
        $state = [ordered]@{ Created = (Get-Date).ToString('o'); Name = $name; Items = @($queue | ForEach-Object { Get-ItemKey $_ }) }
        [IO.File]::WriteAllText($file, ($state | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
        Write-Log "Liste de logiciels enregistrée : $file ($($queue.Count) élément(s))"
        Show-Toast "Liste « $name » enregistrée · $($queue.Count) élément(s)"
    }
    catch { Write-Log "Liste non enregistrée : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Liste non enregistrée (clé en lecture seule ?)' 'err' }
}

function Import-BasketList {
    $files = @(Get-ChildItem -LiteralPath $BasketListDir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if (-not $files.Count) { Show-Toast "Aucune liste dans $BasketListDir : en enregistrer une depuis le panier" 'info'; return }
    $choices = @($files | ForEach-Object { @{ Key = $_.FullName; Label = $_.BaseName; Detail = ('modifiée le {0:dd/MM/yyyy}' -f $_.LastWriteTime); Checked = $false; Enabled = $true } })
    $r = Show-ChoiceDialog 'Charger une liste de logiciels' 'Les éléments de la liste sont ajoutés au panier (ceux déjà cochés restent).' @(@{ Header = 'Listes'; Single = $true; Choices = $choices })
    if ($null -eq $r) { return }
    $f = @($r.Keys | Where-Object { $r[$_] })[0]
    if (-not $f) { return }
    try { $keys = Read-BasketListFile $f } catch { Show-Toast "Liste illisible : $($_.Exception.Message)" 'err'; return }
    $found = @(foreach ($k in $keys) { $script:Items | Where-Object { (Get-ItemKey $_) -eq $k } | Select-Object -First 1 })
    foreach ($it in $found) { $it.Selected = $true }
    Update-Basket
    if ($found.Count) { Show-Basket }
    $missing = $keys.Count - $found.Count
    Write-Log "Liste « $([IO.Path]::GetFileNameWithoutExtension($f)) » chargée : $($found.Count) élément(s)$(if ($missing) { ", $missing absent(s) de ce dossier" })."
    Show-Toast "$($found.Count) élément(s) ajouté(s) au panier$(if ($missing) { " · $missing introuvable(s) ici" })" $(if ($missing) { 'warn' } else { 'ok' })
}
#endregion
