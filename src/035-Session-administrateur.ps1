#region Session administrateur : une seule autorisation Windows pour toute la séance
# Outil lancé sans droits administrateur : chaque correction demandait sa propre autorisation Windows (UAC). À la
# première, une fenêtre administrateur cachée est ouverte une seule fois ; elle lance ensuite les scripts administrateur
# de la séance, sans nouvelle question.
# Sécurité : canal nommé (nom tiré au hasard) réservé au compte de la session ; la fenêtre administrateur ne répond qu'au
# processus de XPhare (numéro vérifié par Windows) porteur du jeton tiré au lancement, et XPhare vérifie de son côté
# qu'il parle bien à la fenêtre qu'il a lancée. Elle ne lance que des scripts de la forme exacte de ceux de l'outil
# (enveloppe d'Invoke-Elevated, ou court lanceur d'un long script vérifié par son empreinte) : tout autre script est
# refusé et repasse par l'autorisation Windows. PowerShell est lancé par son chemin système (ni PATH ni variables
# d'environnement) ; chaque script lancé ou refusé est noté (empreinte, taille, étapes, jamais le contenu) dans
# ProgramData\XPhare-Admin, que seuls les administrateurs peuvent modifier. Elle ne ferme que les processus qu'elle a
# lancés, et se ferme avec XPhare, sur « Fermer la session administrateur », après 30 minutes sans demande ou au plus
# tard après 8 heures.
$AdminAgent = [hashtable]::Synchronized(@{ Pipe = $null; Token = $null; AgentPid = 0; Off = $false; Started = $null; Checked = [datetime]::MinValue })
$AdminAgentArgs = '^-NoProfile -ExecutionPolicy Bypass -EncodedCommand [A-Za-z0-9+/=]+$'
$AdminAgentIdleMinutes = 30
$AdminAgentMaxHours = 8

$AdminAgentNative = @'
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetNamedPipeClientProcessId(IntPtr pipe, out uint pid);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetNamedPipeServerProcessId(IntPtr pipe, out uint pid);
'@

# Contrôle fait par la fenêtre administrateur ($ArgsPattern, $Wrap, $Boot, $Dir définis avant) : texte du script s'il a
# la forme exacte de ceux de l'outil, sinon $null. Long script : fichier Script_<guid>.ps1 du dossier de travail, pas un
# lien, dont l'empreinte est celle du lanceur (le lanceur la revérifie : le texte contrôlé ici est celui qui s'exécute).
$AdminAgentCheck = @'
function Get-ToolScript([string]$ArgLine) {
    if ($ArgLine.Length -gt 32000 -or $ArgLine -cnotmatch $ArgsPattern) { return $null }
    $t = try { [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($ArgLine.Substring($ArgLine.LastIndexOf(' ') + 1))) } catch { return $null }
    $bootRe = '^' + [regex]::Escape($Boot).Replace([regex]::Escape('#FILE#'), "'([^']+)'").Replace([regex]::Escape('#HASH#'), '([0-9A-F]{64})') + '$'
    $m = [regex]::Match($t, $bootRe)
    if ($m.Success) {
        $f = $m.Groups[1].Value; $h = $m.Groups[2].Value
        if ([IO.Path]::GetDirectoryName($f) -ne $Dir.TrimEnd('\') -or [IO.Path]::GetFileName($f) -cnotmatch '^Script_[0-9a-f]{32}\.ps1$') { return $null }
        $item = Get-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        if (-not $item -or $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
        $b = try { [IO.File]::ReadAllBytes($f) } catch { return $null }
        $sha = New-Object Security.Cryptography.SHA256Managed
        if ([BitConverter]::ToString($sha.ComputeHash($b)).Replace('-', '') -cne $h) { return $null }
        $t = [Text.Encoding]::UTF8.GetString($b)
    }
    $i = $Wrap.IndexOf('#SCRIPT#')
    $errRe = [regex]::Escape("'" + $Dir.TrimEnd('\').Replace("'", "''") + '\Resultat_Erreur_') + "[0-9a-f]{8}\.txt'"
    $tailRe = [regex]::Escape($Wrap.Substring($i + 8)).Replace([regex]::Escape('#ERR#'), $errRe) + '\z'
    if (-not $t.StartsWith($Wrap.Substring(0, $i), [StringComparison]::Ordinal) -or $t -cnotmatch $tailRe) { return $null }
    $t
}
'@

# Script de la fenêtre administrateur ($PipeName, $Token, $ParentPid, $UserSid, $IdleMinutes, $MaxHours, $LogPath et le
# contrôle ci-dessus définis avant).
$AdminAgentScript = @'
$ErrorActionPreference = 'Stop'
Add-Type -Namespace XPhareAgent -Name Native -MemberDefinition $Native
$PsExe = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
function Write-AgentLog([string]$Text) {
    if (-not $LogPath) { return }
    try {
        if ((Test-Path -LiteralPath $LogPath) -and (Get-Item -LiteralPath $LogPath).Length -gt 1MB) { Move-Item -LiteralPath $LogPath -Destination "$LogPath.ancien" -Force }
        [IO.File]::AppendAllText($LogPath, ('{0:yyyy-MM-dd HH:mm:ss} | {1}{2}' -f (Get-Date), $Text, "`r`n"), (New-Object Text.UTF8Encoding $false))
    } catch { }
}
function Get-ScriptStamp([string]$Text) {
    $sha = New-Object Security.Cryptography.SHA256Managed
    $h = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-', '').Substring(0, 16)
    $plan = if ($Text -match "XOut 'P' '((?:[^']|'')*)'") { $Matches[1].Replace("''", "'") } else { '' }
    if ($plan.Length -gt 160) { $plan = $plan.Substring(0, 160) + '…' }
    "empreinte $h · $($Text.Length) caractères$(if ($plan) { " · étapes : $plan" })"
}
$sec = New-Object IO.Pipes.PipeSecurity
$sec.AddAccessRule((New-Object IO.Pipes.PipeAccessRule (New-Object Security.Principal.SecurityIdentifier $UserSid), 'ReadWrite', 'Allow'))
$sec.AddAccessRule((New-Object IO.Pipes.PipeAccessRule ([Security.Principal.WindowsIdentity]::GetCurrent().User), 'FullControl', 'Allow'))
$procs = @{}
$parent = Get-Process -Id $ParentPid
$born = Get-Date
$last = Get-Date
Write-AgentLog "Session ouverte pour XPhare (processus $ParentPid, compte $UserSid)"
# Fin : $IdleMinutes sans autre demande que « ping » (XPhare en envoie toutes les 20 s), ou $MaxHours depuis l'ouverture,
# et aucun script en cours.
$over = { (((Get-Date) - $last).TotalMinutes -ge $IdleMinutes -or ((Get-Date) - $born).TotalHours -ge $MaxHours) -and -not @($procs.Values | Where-Object { -not $_.HasExited }).Count }
$why = 'XPhare fermé'
while (-not $parent.HasExited) {
    if (& $over) { $why = 'inactivité ou durée maximale atteinte'; break }
    $srv = New-Object IO.Pipes.NamedPipeServerStream($PipeName, [IO.Pipes.PipeDirection]::InOut, 1, [IO.Pipes.PipeTransmissionMode]::Byte, [IO.Pipes.PipeOptions]::Asynchronous, 65536, 65536, $sec)
    try {
        $ar = $srv.BeginWaitForConnection($null, $null)
        while (-not $ar.AsyncWaitHandle.WaitOne(1000)) { if ($parent.HasExited -or (& $over)) { break } }
        if (-not $ar.IsCompleted) { continue }
        $srv.EndWaitForConnection($ar)
        [uint32]$cp = 0
        if (-not [XPhareAgent.Native]::GetNamedPipeClientProcessId($srv.SafePipeHandle.DangerousGetHandle(), [ref]$cp) -or $cp -ne $ParentPid) { continue }
        $r = New-Object IO.StreamReader($srv, (New-Object Text.UTF8Encoding $false), $false, 65536, $true)
        $w = New-Object IO.StreamWriter($srv, (New-Object Text.UTF8Encoding $false), 4096, $true)
        $w.AutoFlush = $true
        $req = $r.ReadLine() | ConvertFrom-Json
        if ("$($req.Token)" -cne $Token) { continue }
        if ("$($req.Op)" -ne 'ping') { $last = Get-Date }
        $ans = switch ("$($req.Op)") {
            'ping'  { 'pong' }
            'run'   {
                $text = Get-ToolScript "$($req.Args)"
                if ($null -eq $text) {
                    Write-AgentLog "REFUSÉ : script hors de la forme des scripts de l'outil ($("$($req.Args)".Length) caractères) : autorisation Windows redemandée"
                    'refused'
                }
                else {
                    $p = Start-Process -FilePath $PsExe -ArgumentList "$($req.Args)" -PassThru -WindowStyle $(if ($req.Hidden) { 'Hidden' } else { 'Normal' })
                    $null = $p.Handle
                    $procs[$p.Id] = $p
                    Write-AgentLog "Lancé (processus $($p.Id)) : $(Get-ScriptStamp $text)"
                    "$($p.Id)"
                }
            }
            'state' { $p = $procs[[int]$req.Id]; if (-not $p) { 'gone' } elseif ($p.HasExited) { $c = $p.ExitCode; $procs.Remove([int]$req.Id); Write-AgentLog "Terminé (processus $($req.Id), code $c)"; "exit|$c" } else { 'run' } }
            'kill'  { $p = $procs[[int]$req.Id]; if ($p) { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null; Write-AgentLog "Arrêté par le technicien (processus $($p.Id))" }; 'ok' } else { 'no' } }
            'quit'  { 'bye' }
            default { 'refused' }
        }
        $w.WriteLine("$ans")
        if ($ans -eq 'bye') { $why = 'fermée depuis XPhare'; break }
    }
    catch { }
    finally { $srv.Dispose() }
}
Write-AgentLog "Session fermée ($why)"
'@

function Initialize-AdminAgentType {
    if (-not ('XPhareAgent.Native' -as [type])) { Add-Type -Namespace XPhareAgent -Name Native -MemberDefinition $AdminAgentNative }
}

# Commande encodée de la fenêtre administrateur. $AdmScript : préparation du dossier du journal (définit $adm) ; il
# n'est pas journalisé si ce dossier n'est pas sûr.
function Get-AdminAgentCommand([string]$Pipe, [string]$Token, [int]$ParentPid, [string]$UserSid, [string]$AdmScript = $AdminDirScript) {
    $head = "`$PipeName = $(ConvertTo-PsLiteral $Pipe); `$Token = '$Token'; `$ParentPid = $ParentPid; `$UserSid = '$UserSid'; " +
            "`$ArgsPattern = $(ConvertTo-PsLiteral $AdminAgentArgs); `$Native = $(ConvertTo-PsLiteral $AdminAgentNative); " +
            "`$Wrap = $(ConvertTo-PsLiteral $ElevatedWrap); `$Boot = $(ConvertTo-PsLiteral $ScriptBoot); `$Dir = $(ConvertTo-PsLiteral $WorkDir); " +
            "`$IdleMinutes = $AdminAgentIdleMinutes; `$MaxHours = $AdminAgentMaxHours`r`n" +
            "`$LogPath = `$null`r`ntry {`r`n$AdmScript`r`n`$LogPath = Join-Path `$adm 'SessionAdmin.log'`r`n} catch { }`r`n"
    [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($head + $AdminAgentCheck + "`r`n" + $AdminAgentScript))
}

# Une demande à la fenêtre administrateur : réponse (texte), ou erreur si elle ne répond pas.
function Invoke-AdminAgentCall([hashtable]$Request, [int]$TimeoutMs = 3000) {
    if (-not $AdminAgent.Pipe) { throw 'session administrateur fermée' }
    $c = New-Object IO.Pipes.NamedPipeClientStream('.', $AdminAgent.Pipe, [IO.Pipes.PipeDirection]::InOut)
    try {
        $c.Connect($TimeoutMs)
        [uint32]$sp = 0
        if (-not [XPhareAgent.Native]::GetNamedPipeServerProcessId($c.SafePipeHandle.DangerousGetHandle(), [ref]$sp) -or $sp -ne $AdminAgent.AgentPid) { throw 'canal de la session administrateur non reconnu' }
        $w = New-Object IO.StreamWriter($c, (New-Object Text.UTF8Encoding $false), 4096, $true)
        $w.AutoFlush = $true
        $r = New-Object IO.StreamReader($c, (New-Object Text.UTF8Encoding $false), $false, 4096, $true)
        $req = @{}; foreach ($k in $Request.Keys) { $req[$k] = $Request[$k] }
        $req.Token = $AdminAgent.Token
        $w.WriteLine(($req | ConvertTo-Json -Compress))
        "$($r.ReadLine())"
    }
    finally { $c.Dispose() }
}

# Fenêtre administrateur ouverte et qui répond ? (vérifié au plus toutes les 20 secondes)
function Test-AdminAgent {
    if ($IsAdmin -or -not $AdminAgent.Pipe -or $AdminAgent.Starting) { return $false }
    if (((Get-Date) - $AdminAgent.Checked).TotalSeconds -lt 20) { return $true }
    # Canal à un seul client à la fois : un ping manqué n'est pas une fermeture, trois de suite oui.
    $ok = $false
    for ($i = 0; $i -lt 3 -and -not $ok; $i++) { $ok = try { (Invoke-AdminAgentCall @{ Op = 'ping' } 1500) -eq 'pong' } catch { $false } }
    if ($ok) { $AdminAgent.Checked = Get-Date } else { Write-Log 'Session administrateur fermée (inactivité, durée maximale ou plus de réponse) : une autorisation sera redemandée' 'WARN'; $AdminAgent.Pipe = $null }
    $ok
}

# Ouverture (une autorisation Windows). Refusée : chaque correction redemande, comme avant, sans reproposer la session.
function Start-AdminAgent {
    if ($IsAdmin -or $SelfTest -or $AdminAgent.Off) { return $false }
    # Ouverture déjà en cours (rappel pendant l'attente, via Update-UI) : pas de seconde fenêtre d'autorisation.
    if ($AdminAgent.Starting) { return $false }
    if (Test-AdminAgent) { return $true }
    $AdminAgent.Starting = $true
    try { Open-AdminAgent } finally { $AdminAgent.Starting = $false }
}
function Open-AdminAgent {
    Initialize-AdminAgentType
    $bytes = New-Object byte[] 32
    $rng = New-Object Security.Cryptography.RNGCryptoServiceProvider
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $token = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    $pipe = "XPhare-$([guid]::NewGuid().ToString('N'))"
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $enc = Get-AdminAgentCommand $pipe $token $PID $sid
    Write-Log 'Session administrateur : une seule autorisation Windows pour toutes les corrections de la séance…'
    try { $p = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $enc" -Verb RunAs -WindowStyle Hidden -PassThru -ErrorAction Stop }
    catch {
        $AdminAgent.Off = $true
        Write-Log "  Session administrateur non ouverte ($($_.Exception.Message)) : une autorisation sera demandée à chaque correction" 'WARN'
        return $false
    }
    $AdminAgent.Pipe = $pipe; $AdminAgent.Token = $token; $AdminAgent.AgentPid = $p.Id; $AdminAgent.Checked = [datetime]::MinValue
    $until = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $until) {
        $ok = try { (Invoke-AdminAgentCall @{ Op = 'ping' } 500) -eq 'pong' } catch { $false }
        if ($ok) {
            $AdminAgent.Checked = Get-Date; $AdminAgent.Started = Get-Date
            Write-Log "  Session administrateur ouverte : plus d'autorisation à donner pour les scripts de l'outil (fermée après $AdminAgentIdleMinutes min sans demande, $AdminAgentMaxHours h au plus, ou avec XPhare)"
            Show-Toast 'Session administrateur ouverte : plus de demande d''autorisation pendant la séance' 'info'
            return $true
        }
        Update-UI; Start-Sleep -Milliseconds 150
    }
    $AdminAgent.Pipe = $null; $AdminAgent.Off = $true
    # Fenêtre lancée mais muette : arrêtée (elle ne doit pas rester ouverte sans suivi).
    try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { Write-Log "  Session administrateur muette non arrêtée : $($_.Exception.Message)" 'WARN' }
    Write-Log '  Session administrateur sans réponse : une autorisation sera demandée à chaque correction' 'WARN'
    $false
}

function Stop-AdminAgent {
    if ($AdminAgent.Pipe) { try { [void](Invoke-AdminAgentCall @{ Op = 'quit' } 1500) } catch { } }
    $AdminAgent.Pipe = $null; $AdminAgent.Off = $true
    Write-Log 'Session administrateur fermée : une autorisation sera demandée à chaque correction'
}

# Script lancé par la fenêtre administrateur : numéro du processus, ou $null (refusé, plus de réponse) : l'appelant
# demande alors l'autorisation Windows habituelle.
function Start-AgentProcess([string]$Arguments, [bool]$Hidden) {
    if ($Arguments -notmatch $AdminAgentArgs -or -not (Test-AdminAgent)) { return $null }
    $a = try { Invoke-AdminAgentCall @{ Op = 'run'; Args = $Arguments; Hidden = $Hidden } 5000 } catch { $null }
    if ($a -match '^\d+$') { return [int]$a }
    if ($a -eq 'refused') { Write-Log '  Script refusé par la session administrateur (forme inattendue) : autorisation Windows demandée' 'WARN' }
    $null
}

# Équivalent du processus (HasExited, ExitCode, Id) pour un script lancé par la fenêtre administrateur.
function New-AgentProcessHandle([int]$Id) {
    $h = [pscustomobject]@{ Id = $Id; ExitCode = $null; Done = $false; Checked = [datetime]::MinValue; Handle = $null; LostSince = $null }
    Add-Member -InputObject $h -MemberType ScriptProperty -Name HasExited -Value {
        if ($this.Done) { return $true }
        if (((Get-Date) - $this.Checked).TotalMilliseconds -lt 500) { return $false }
        $this.Checked = Get-Date
        $a = try { "$(Invoke-AdminAgentCall @{ Op = 'state'; Id = $this.Id })" } catch { 'lost' }
        # Canal occupé (un client à la fois) ou réponse vide : on resonde ; perdu après 15 s sans réponse seulement
        # (durée, et non nombre d'essais : l'interface peut sonder plus ou moins souvent).
        if ($a -eq 'lost' -or -not $a) {
            if (-not $this.LostSince) { $this.LostSince = Get-Date }
            elseif (((Get-Date) - $this.LostSince).TotalSeconds -ge 15) { $this.ExitCode = 1; $this.Done = $true }
            return $this.Done
        }
        $this.LostSince = $null
        if ($a -like 'exit|*') { $this.ExitCode = [int]($a.Split('|')[1]); $this.Done = $true }
        elseif ($a -ne 'run') { $this.ExitCode = 1; $this.Done = $true }
        $this.Done
    }
    $h
}
#endregion
