#region Intervention : ticket, durée, liste de fin, rapport par mail, inventaire du poste
# Ce qui entoure le diagnostic côté technicien : n° de ticket et durée repris dans le rapport et l'export, vérifications
# de fin d'intervention cochées avec le client, rapport joint à un brouillon Outlook (le technicien relit et envoie
# lui-même), inventaire du poste (matériel, garantie, logiciels et mises à jour disponibles).

$script:TicketNumber = ''
$script:EndChecks = @()        # vérifications de fin : @{ Text; Done }
$TicketMaxLength = 40

# N° de ticket : lettres, chiffres et - _ # / . espace, 40 caractères au plus (repris dans des noms de fichiers et du HTML).
function Test-TicketNumber([string]$Value) {
    $v = "$Value".Trim()
    $v.Length -le $TicketMaxLength -and $v -match '^[\p{L}\p{N}\-_#/. ]*$'
}

function Set-TicketNumber {
    $v = "$(Show-XInput "N° du ticket ou de la demande (repris dans le rapport, l'export et le mail) :" 'XPhare · Ticket' $script:TicketNumber)".Trim()
    # Annuler rend aussi une valeur vide : effacement d'un n° existant seulement sur confirmation.
    if (-not $v -and $script:TicketNumber -and (Show-XMessage "Effacer le n° de ticket $($script:TicketNumber) ?" 'XPhare · Ticket' 'YesNo' 'Question') -ne 'Yes') { return }
    if (-not (Test-TicketNumber $v)) { Show-Toast "N° de ticket refusé : $TicketMaxLength caractères au plus, lettres, chiffres, - _ # / ." 'warn'; return }
    $script:TicketNumber = $v
    if ($v) { Write-Log "Intervention : ticket n° $v" }
    if ($script:View -eq 'Diag') { Update-DiagBar }
}

# Durée lisible entre deux instants : « 7 min », « 1 h 05 ».
function Format-InterventionDuration([datetime]$Start, [datetime]$End) {
    $m = [int][Math]::Max(0, [Math]::Round(($End - $Start).TotalMinutes))
    if ($m -lt 60) { "$m min" } else { '{0} h {1:D2}' -f [int][Math]::Floor($m / 60), ($m % 60) }
}

# Ligne d'en-tête du rapport et du mail : ticket et durée de l'intervention.
function Get-InterventionLine([string]$Ticket, [datetime]$Start, [datetime]$End) {
    @(@(if ($Ticket) { "Ticket n° $Ticket" }) + @('Intervention de {0:HH:mm} à {1:HH:mm} ({2})' -f $Start, $End, (Format-InterventionDuration $Start $End))) -join ' · '
}

# --- Vérifications de fin d'intervention : liste par défaut, complétée ou réduite par le catalogue (Fin;texte;;Oui|Non|Masquer).
$EndChecklistDefault = @(
    'Le problème signalé est réglé, constaté avec le client'
    'Les impressions fonctionnent'
    'La messagerie s''ouvre, envoie et reçoit'
    'Les lecteurs réseau et les partages sont accessibles'
    'La sauvegarde est active et récente'
    'Les mises à jour en attente sont lancées ou notées'
    'La session de l''utilisateur est rouverte, le bureau en ordre'
    'Le client est informé de ce qui a été fait'
)
function Get-EndChecklist($Default, $Catalog) {
    $list = New-Object System.Collections.ArrayList
    foreach ($t in $Default) { [void]$list.Add(@{ Text = $t; Checked = $false }) }
    foreach ($c in @($Catalog)) {
        $same = @($list | Where-Object { $_.Text -eq $c.Text })
        foreach ($s in $same) { [void]$list.Remove($s) }
        if (-not $c.Hide) { [void]$list.Add(@{ Text = $c.Text; Checked = [bool]$c.Checked }) }
    }
    , $list
}

function Show-EndChecklist {
    $items = Get-EndChecklist $EndChecklistDefault $CatalogEndChecks
    $i = 0
    $choices = @(foreach ($x in $items) { $i++; @{ Key = "fin$i"; Label = $x.Text; Detail = ''; Checked = $x.Checked -or [bool]@($script:EndChecks | Where-Object { $_.Text -eq $x.Text -and $_.Done }).Count; Enabled = $true } })
    $r = Show-ChoiceDialog 'Fin d''intervention' 'Cocher ce qui a été vérifié avec le client. Le reste sera noté « non vérifié » dans le rapport.' @(@{ Header = 'Vérifications'; Choices = $choices })
    if ($null -eq $r) { return $false }
    $i = 0
    $script:EndChecks = @(foreach ($x in $items) { $i++; @{ Text = $x.Text; Done = [bool]$r["fin$i"] } })
    $done = @($script:EndChecks | Where-Object Done).Count
    Write-Log "Fin d'intervention : $done vérification(s) faite(s) sur $($script:EndChecks.Count)."
    $true
}

# Parcours complet : ticket (facultatif), vérifications, rapport, puis brouillon de mail si Outlook ou la messagerie le permet.
function Invoke-EndOfIntervention {
    if ($script:DiagBusy -or (Test-RunBusy)) { return }
    if (-not $script:TicketNumber -and -not $SelfTest) { Set-TicketNumber }
    if (-not (Show-EndChecklist) -and -not $SelfTest) { return }
    # Ce qui a été fait à la main : proposé aux autres techniciens (guide appris).
    try { Request-LearnedGuide } catch { Write-Log "Guide proposé non enregistré : $($_.Exception.Message)" 'WARN' }
    $file = Export-DiagReport -NoOpen
    if (-not $file) { return }
    if ($SelfTest) { return $file }
    $gain = if ($script:LastBalance -and $script:LastBalance.Saved.Saved -gt 0) {
        $mo = $script:LastBalance.Month
        "`n`nTemps gagné grâce à XPhare (estimation) : $(Format-Minutes $script:LastBalance.Saved.Saved)$(if ($mo.Count -gt 1) { " · ce mois-ci : $(Format-Minutes $mo.Minutes) sur $($mo.Count) interventions" })."
    } else { '' }
    $ans = Show-XMessage "Rapport prêt :`n$file$gain`n`nPréparer un mail au client avec le rapport en pièce jointe ?`n(Le mail s'ouvre en brouillon : vous le relisez et l'envoyez vous-même.)" 'XPhare · Fin d''intervention' 'YesNo' 'Question'
    if ($ans -eq 'Yes') { Send-ReportMail $file } elseif (-not $script:TroubleQuiet) { Start-Process $file }
}

# --- Rapport par mail : brouillon Outlook avec pièce jointe ; sans Outlook, messagerie par défaut (pièce à joindre à la main).
function Format-ReportMailBody([string]$Problem, $sante, [int]$Works, [int]$Remaining, [string]$Intervention) {
    $lines = @('Bonjour,', '', "Vous trouverez ci-joint le rapport de notre intervention sur le poste $env:COMPUTERNAME.")   # une seule ligne (la virgule passe avant +)
    if ($Intervention) { $lines += $Intervention }
    $lines += ''
    if ($Problem) { $lines += "Problème signalé : $Problem" }
    $lines += "Santé du poste selon le diagnostic : $($sante.Now) / 100 (au début : $($sante.First) / 100)."
    $lines += $(if ($Works) { "$Works action(s) réalisée(s), détaillée(s) dans le rapport." } else { 'Analyse seulement : aucune correction appliquée.' })
    $lines += $(if ($Remaining) { "$Remaining point(s) restent à surveiller, listés dans le rapport." } else { 'Tous les points analysés sont en ordre.' })
    $lines += @('', 'Cordialement,')
    $lines -join "`r`n"
}

function Get-ReportMailParts {
    $p = Measure-DiagProgress $script:DiagFirst $script:DiagResults
    $line = Get-InterventionLine $script:TicketNumber $script:DiagSessionStart (Get-Date)
    $subject = "Rapport d'intervention · $env:COMPUTERNAME$(if ($script:TicketNumber) { " · ticket $($script:TicketNumber)" })"
    @{ Subject = $subject; Body = Format-ReportMailBody (Get-DiagProblemText) $p @(Get-DiagSessionWorks).Count $p.Remaining $line }
}

function Send-ReportMail([string]$File) {
    if (-not $File -or -not (Test-Path -LiteralPath $File)) { Show-Toast 'Rapport introuvable' 'err'; return }
    $pdf = [IO.Path]::ChangeExtension($File, '.pdf')
    if (Test-Path -LiteralPath $pdf) { $File = $pdf }   # le PDF s'ouvre partout, y compris sur un téléphone
    $m = Get-ReportMailParts
    try {
        $ol = New-Object -ComObject Outlook.Application -ErrorAction Stop
        $mail = $ol.CreateItem(0)
        $mail.Subject = $m.Subject
        $mail.Body = $m.Body
        [void]$mail.Attachments.Add($File)
        $mail.Display($false)
        Write-Log "Rapport joint à un brouillon Outlook : $(Split-Path -Leaf $File)"
        Show-Toast 'Brouillon Outlook prêt : relire puis envoyer'
    }
    catch {
        Write-Log "Outlook indisponible ($($_.Exception.Message)) : messagerie par défaut, rapport à joindre à la main." 'WARN'
        $uri = 'mailto:?subject=' + [uri]::EscapeDataString($m.Subject) + '&body=' + [uri]::EscapeDataString($m.Body)
        $mail = try { Start-Process $uri -ErrorAction Stop; $true } catch { Write-Log "Aucune messagerie par défaut : $($_.Exception.Message)" 'WARN'; $false }
        Start-Process explorer.exe "/select,`"$File`""
        Show-Toast $(if ($mail) { 'Mail ouvert sans pièce jointe : glisser le rapport sélectionné dans l''Explorateur' } else { 'Aucune messagerie sur ce poste : rapport sélectionné dans l''Explorateur, à envoyer à la main' }) 'info'
    }
}

# --- Inventaire du poste : matériel, garantie, logiciels, mises à jour disponibles (winget).
# Page de garantie du constructeur pour un n° de série (Dell, Lenovo ; HP demande le n° sur sa page).
function Get-WarrantyUrl([string]$Maker, [string]$Serial) {
    $s = "$Serial".Trim()
    if (-not $s -or $s -match '(?i)^(default|to be filled|0+$|system serial number|none)') { return '' }
    $e = [uri]::EscapeDataString($s)
    switch -Regex ($Maker) {
        'Dell'             { "https://www.dell.com/support/home/fr-fr/product-support/servicetag/$e/overview"; break }
        'Lenovo'           { "https://pcsupport.lenovo.com/fr/fr/products/$e/warranty"; break }
        '^(HP|Hewlett)'    { 'https://support.hp.com/fr-fr/check-warranty'; break }
        default            { '' }
    }
}

# Tableau de « winget upgrade » : une ligne par logiciel, terminée par la source (winget ou msstore), lue de droite à
# gauche (le nom peut contenir des espaces, pas l'identifiant ni les versions). Indépendant de la langue de winget.
function ConvertFrom-WingetUpgrade([string[]]$Lines) {
    foreach ($l in $Lines) {
        $t = @("$l".Trim() -split '\s+')
        if ($t.Count -lt 5 -or $t[-1] -notmatch '^(winget|msstore)$') { continue }
        $avail = $t[-2]; $ver = $t[-3]; $idIdx = $t.Count - 4
        if ($t[$idIdx] -in '<', '>') { $ver = "$($t[$idIdx]) $ver"; $idIdx-- }
        if ($idIdx -lt 1 -or $t[$idIdx] -notmatch '^[\w\-]+(\.[\w\-+]+)+$') { continue }
        [pscustomobject]@{ Name = ($t[0..($idIdx - 1)] -join ' '); Id = $t[$idIdx]; Version = $ver; Available = $avail; Source = $t[-1] }
    }
}

# Relevé fait en arrière-plan (WMI et winget prennent quelques secondes) : objet sérialisable.
function Get-PosteInventory([bool]$WithUpdates) {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $apps = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent -and -not $_.ParentKeyName } |
        ForEach-Object { [pscustomobject]@{ Name = "$($_.DisplayName)".Trim(); Version = "$($_.DisplayVersion)"; Publisher = "$($_.Publisher)"; Installed = "$($_.InstallDate)" } } |
        Sort-Object Name -Unique)
    $updates = @()
    if ($WithUpdates) {
        $wg = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
        if ($wg) {
            $job = Start-Job -ScriptBlock { param($w) [Console]::OutputEncoding = [Text.Encoding]::UTF8; & $w upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>$null } -ArgumentList $wg
            if (Wait-Job $job -Timeout 90) { $updates = @(ConvertFrom-WingetUpgrade @(Receive-Job $job)) } else { $updates = $null }
            Remove-Job $job -Force -ErrorAction SilentlyContinue
        }
    }
    [pscustomobject]@{
        Date = (Get-Date).ToString('s'); Pc = $env:COMPUTERNAME; Maker = "$($cs.Manufacturer)".Trim(); Model = "$($cs.Model)".Trim()
        Serial = "$($bios.SerialNumber)".Trim() -replace '(?i)^\s*(to be filled.*|default string|system serial number|not (specified|available|applicable)|none|n/?a|0+)\s*$', ''; Bios = "$($bios.SMBIOSBIOSVersion)"; BiosDate = $(if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString('dd/MM/yyyy') })
        Cpu = "$(@(Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue)[0].Name)".Trim(); RamGb = [Math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
        Os = "$($os.Caption) $($os.Version)"; OsInstalled = $(if ($os.InstallDate) { $os.InstallDate.ToString('dd/MM/yyyy') })
        Disks = @(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | ForEach-Object { '{0} ({1:N0} Go)' -f "$($_.Model)".Trim(), ($_.Size / 1GB) })
        Gpu = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name)".Trim() })
        Nics = @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = True' -ErrorAction SilentlyContinue | Where-Object { $_.Description -notmatch 'loopback|npcap' } | ForEach-Object { '{0} · {1} · {2}' -f "$($_.Description)".Trim(), $_.MACAddress, (@($_.IPAddress) -join ', ') })
        Apps = $apps; Updates = $updates
    }
}

function ConvertTo-InventoryHtml($Inv) {
    $h = { param($s) [Net.WebUtility]::HtmlEncode("$s") }
    $warranty = Get-WarrantyUrl $Inv.Maker $Inv.Serial
    $rows = [ordered]@{ 'Fabricant et modèle' = "$($Inv.Maker) $($Inv.Model)"; 'N° de série' = $(if ($Inv.Serial) { $Inv.Serial } else { 'non renseigné' }); 'BIOS' = "$($Inv.Bios) du $($Inv.BiosDate)"
                        'Processeur' = $Inv.Cpu; 'Mémoire' = ('{0:0.#} Go' -f $Inv.RamGb); 'Disques' = ($Inv.Disks -join ' · '); 'Carte graphique' = ($Inv.Gpu -join ' · ')
                        'Windows' = "$($Inv.Os) (installé le $($Inv.OsInstalled))"; 'Réseau' = ($Inv.Nics -join ' / ') }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("<!DOCTYPE html><html lang=`"fr`"><head><meta charset=`"utf-8`"><title>Inventaire · $(& $h $Inv.Pc)</title><style>body{font-family:Segoe UI,Arial,sans-serif;color:#1d1d22;margin:32px auto;max-width:980px;padding:0 20px} h1{font-size:24px} h2{font-size:15px;text-transform:uppercase;color:#0067C0;border-bottom:2px solid #0067C0;padding-bottom:4px;margin-top:26px} table{border-collapse:collapse;width:100%;font-size:13px} td,th{border-bottom:1px solid #eee;padding:5px 8px;text-align:left;vertical-align:top} th{background:#f6f6f8} .meta{color:#666;font-size:13px} .up{color:#8a5d00;font-weight:600}</style></head><body>")
    [void]$sb.Append("<div class=`"meta`">$(& $h $Brand.Name.ToUpper())</div><h1>Inventaire du poste $(& $h $Inv.Pc)</h1><div class=`"meta`">Relevé du $('{0:dd/MM/yyyy à HH:mm}' -f [datetime]$Inv.Date)</div><h2>Matériel et système</h2><table>")   # controle-ok : relevé fait à l'instant, en mémoire
    foreach ($k in $rows.Keys) { [void]$sb.Append("<tr><th style=`"width:24%`">$(& $h $k)</th><td>$(& $h $rows[$k])</td></tr>") }
    if ($warranty) { [void]$sb.Append("<tr><th>Garantie</th><td><a href=`"$(& $h $warranty)`">Voir la garantie chez le constructeur</a></td></tr>") }
    [void]$sb.Append('</table>')
    if ($null -eq $Inv.Updates) { [void]$sb.Append('<h2>Mises à jour des logiciels</h2><p>winget n''a pas répondu à temps : relancer l''inventaire.</p>') }
    elseif (@($Inv.Updates).Count) {
        [void]$sb.Append("<h2>Mises à jour disponibles ($(@($Inv.Updates).Count))</h2><table><tr><th>Logiciel</th><th>Installée</th><th>Disponible</th></tr>")
        foreach ($u in $Inv.Updates) { [void]$sb.Append("<tr><td>$(& $h $u.Name)</td><td>$(& $h $u.Version)</td><td class=`"up`">$(& $h $u.Available)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append("<h2>Logiciels installés ($(@($Inv.Apps).Count))</h2><table><tr><th>Nom</th><th>Version</th><th>Éditeur</th></tr>")
    foreach ($a in $Inv.Apps) { [void]$sb.Append("<tr><td>$(& $h $a.Name)</td><td>$(& $h $a.Version)</td><td>$(& $h $a.Publisher)</td></tr>") }
    [void]$sb.Append("</table><p class=`"meta`">Inventaire établi avec XPhare $ToolVersion.</p></body></html>")
    $sb.ToString()
}

function Export-PosteInventory {
    if ($script:DiagBusy -or (Test-RunBusy)) { return }
    $withUpdates = $SelfTest -or (Show-XMessage "Chercher aussi les mises à jour disponibles des logiciels (winget, jusqu'à une minute et demie) ?" 'XPhare · Inventaire du poste' 'YesNo' 'Question') -eq 'Yes'
    $script:DiagBusy = 'Inventory'
    $StatusText.Text = 'Inventaire du poste…'
    try {
        $inv = @(Invoke-InBackground -Functions 'ConvertFrom-WingetUpgrade', 'Get-PosteInventory' -Variables @{ WantUpdates = [bool]($withUpdates -and -not $SelfTest) } -Script { Get-PosteInventory $WantUpdates })[0]
    }
    catch { $inv = $null; Write-Log "Inventaire impossible : $($_.Exception.Message)" 'ERROR' }
    finally { $script:DiagBusy = $null; $StatusText.Text = '' }
    if (-not $inv) { Show-Toast 'Inventaire impossible (voir le journal)' 'err'; return }
    $base = Join-Path $LogDir ('Inventaire_{0}_{1:yyyyMMdd_HHmm}' -f $env:COMPUTERNAME, (Get-Date))
    try {
        [IO.File]::WriteAllText("$base.html", (ConvertTo-BrandHtml (ConvertTo-InventoryHtml $inv)), (New-Object Text.UTF8Encoding $true))
        @($inv.Apps) | Export-Csv -LiteralPath "$base.csv" -Delimiter ';' -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
        foreach ($f in "$base.html", "$base.csv") {
            $shared = Get-SharedFile (Split-Path -Leaf $f) 'Inventaires'
            if ($shared) { try { Copy-Item -LiteralPath $f -Destination $shared -Force -ErrorAction Stop } catch { Write-Log "Inventaire non copié dans le dossier commun : $($_.Exception.Message)" 'WARN' } }
        }
        Write-Log ("Inventaire du poste : {0} logiciel(s){1} · {2}.html" -f @($inv.Apps).Count, $(if (@($inv.Updates | Where-Object { $_ }).Count) { ", $(@($inv.Updates | Where-Object { $_ }).Count) mise(s) à jour disponible(s)" }), $base)
        if (-not $script:TroubleQuiet -and -not $SelfTest) { Start-Process "$base.html" }
        Show-Toast 'Inventaire du poste prêt'
        "$base.html"
    }
    catch { Write-Log "Inventaire non enregistré : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Inventaire non enregistré (voir le journal)' 'err' }
}
#endregion
