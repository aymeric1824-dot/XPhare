#region Remise au client : page simple, sans jargon, à montrer ou imprimer pour l'utilisateur du poste

# Verdict en mots simples selon le score de santé (mêmes seuils que la jauge).
function Get-ClientVerdict([int]$Score) {
    if ($Score -ge 85) { return @{ Title = 'Votre ordinateur est en bon état'; Text = 'Il peut être utilisé normalement.'; Color = '#2E9E46' } }
    if ($Score -ge 60) { return @{ Title = 'Votre ordinateur fonctionne, quelques points sont à surveiller'; Text = 'Rien d''urgent, mais les points ci-dessous méritent d''être réglés prochainement.'; Color = '#C98A00' } }
    @{ Title = 'Votre ordinateur a besoin d''une intervention complémentaire'; Text = 'Certains problèmes n''ont pas pu être réglés aujourd''hui : voir ci-dessous.'; Color = '#D93025' }
}

# Conseils : quelques bons réflexes, plus un conseil par problème restant reconnu (mots du libellé ou du détail).
$HandoverAdviceRules = @(
    @{ Match = 'espace (libre|disque)|place libre|disque (presque )?plein|se remplit|stockage'; Text = 'Votre disque se remplit : videz la Corbeille et le dossier Téléchargements de temps en temps.' }
    @{ Match = 'batterie'; Text = 'La batterie a perdu de sa capacité : prévoyez son remplacement si l''autonomie devient gênante.' }
    @{ Match = 'sauvegarde|backup|historique des fichiers'; Text = 'Vérifiez que vos fichiers importants sont sauvegardés (clé, disque externe ou OneDrive).' }
    @{ Match = 'mise.? à jour|windows update|correctif'; Text = 'Laissez Windows installer ses mises à jour et redémarrez quand il le demande.' }
    @{ Match = 'antivirus|defender|menace'; Text = 'Ne désactivez pas l''antivirus, même pour installer un logiciel.' }
    @{ Match = 'mémoire vive|\bram\b|mémoire (saturée|insuffisante)'; Text = 'Fermez les programmes que vous n''utilisez pas : l''ordinateur sera plus rapide.' }
)
$HandoverAdviceDefault = @(
    'Redémarrez votre ordinateur au moins une fois par semaine (pas seulement le mettre en veille).'
    'Méfiez-vous des courriels qui demandent un mot de passe ou un paiement urgent : en cas de doute, appelez-nous.'
)
function Get-HandoverAdvice($Remaining) {
    $text = (@($Remaining) | ForEach-Object { "$($_.Label) $($_.Detail)" }) -join ' '
    $specific = @($HandoverAdviceRules | Where-Object { $text -match "(?i)$($_.Match)" } | ForEach-Object Text)
    @($specific + $HandoverAdviceDefault | Select-Object -Unique)
}

# Page HTML. $Data : Pc, Date, Ticket, Problem, Score, First, Done (actions réussies), Fixed (points réglés), Remaining (Label, Detail, State).
function ConvertTo-ClientHandoverHtml($Data) {
    $h = { param($s) ConvertTo-HtmlText "$s" }
    $v = Get-ClientVerdict $Data.Score
    $done = @(@($Data.Done) + @($Data.Fixed) | Where-Object { $_ } | Select-Object -Unique)
    $left = @($Data.Remaining | Sort-Object @{ Expression = { if ($_.State -eq 'err') { 0 } else { 1 } } })
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Votre intervention · $(& $h $Data.Pc)</title><style>
body{font-family:Segoe UI,Arial,sans-serif;color:#1d1d22;margin:36px auto;max-width:760px;padding:0 22px;font-size:15px;line-height:1.5}
h1{font-size:28px;margin:4px 0} h2{font-size:17px;color:#0067C0;margin:28px 0 8px} .brand{font-weight:700;font-size:13px;letter-spacing:.1em;color:#0067C0}
.meta{color:#666;font-size:13px} .verdict{border-left:6px solid $($v.Color);background:#f7f7f9;padding:14px 18px;border-radius:6px;margin-top:18px}
.verdict b{font-size:19px;color:$($v.Color)} ul{padding-left:22px} li{margin:4px 0} .todo li::marker{color:#C98A00}
.sign{display:flex;gap:40px;margin-top:44px} .sign div{flex:1;border-top:1px solid #999;padding-top:6px;font-size:12px;color:#666}
.why{display:block;color:#555;font-size:13px} .made{margin-top:30px;color:#999;font-size:11px;text-align:center}
@media print{body{margin:0}}
</style></head><body><div class="brand">$(& $h $Brand.Name.ToUpper())</div><h1>Votre intervention</h1>
<div class="meta">Ordinateur $(& $h $Data.Pc) · $('{0:dd/MM/yyyy}' -f $Data.Date)$(if ($Data.Ticket) { " · demande n° $(& $h $Data.Ticket)" })</div>
<div class="verdict"><b>$(& $h $v.Title)</b><div>$(& $h $v.Text)</div></div>
"@)
    if ($Data.Problem) { [void]$sb.Append("<h2>Ce que vous nous avez signalé</h2><p>$(& $h $Data.Problem)</p>") }
    $ba = if ($Data.Balance) { ConvertTo-BeforeAfterHtml $Data.Balance } else { '' }
    if ($ba) { [void]$sb.Append("<h2>Avant / après notre passage</h2>$ba") }
    [void]$sb.Append('<h2>Ce que nous avons fait</h2>')
    if ($done.Count) { [void]$sb.Append('<ul>' + (($done | Select-Object -First 25 | ForEach-Object { "<li>$(& $h $_)</li>" }) -join '') + '</ul>') }
    elseif ($left.Count) { [void]$sb.Append('<p>Nous avons contrôlé votre ordinateur. Aucune réparation n''a encore été faite : les points à traiter sont ci-dessous.</p>') }
    else { [void]$sb.Append('<p>Nous avons contrôlé votre ordinateur : aucune réparation n''a été nécessaire.</p>') }
    [void]$sb.Append('<h2>Ce qu''il reste à prévoir</h2>')
    if ($left.Count) {
        $items = foreach ($x in $left | Select-Object -First 10) {
            $why = Get-PlainExplanation $x.Label $x.Detail
            $span = if ($why) { '<span class="why">' + (& $h $why) + '</span>' } else { '' }
            $mark = if ($x.State -eq 'err') { ' <b>(important)</b>' } else { '' }
            '<li>' + (& $h $x.Label) + $mark + $span + '</li>'
        }
        [void]$sb.Append('<ul class="todo">' + ($items -join '') + '</ul>')
    }
    else { [void]$sb.Append('<p>Rien : tout est en ordre.</p>') }
    [void]$sb.Append('<h2>Nos conseils</h2><ul>' + ((Get-HandoverAdvice $left | ForEach-Object { "<li>$(& $h $_)</li>" }) -join '') + '</ul>')
    [void]$sb.Append('<div class="sign"><div>Le technicien</div><div>Le client</div></div><div class="made">Réalisé avec XPhare</div></body></html>')
    ConvertTo-BrandHtml $sb.ToString()
}

# Données de la séance : diagnostic s'il y en a un, sinon dernier contrôle du poste.
function Get-ClientHandoverData {
    $done = @(Get-DiagSessionWorks | Where-Object Etat -eq 'OK' | ForEach-Object { "$($_.Element)" })
    if ($script:DiagResults.Count) {
        $p = Measure-DiagProgress $script:DiagFirst $script:DiagResults
        $rows = @(foreach ($k in $script:DiagResults.Keys) { foreach ($r in $script:DiagResults[$k].Rows | Where-Object State -ne 'ok') { $r } })
        $fixed = @($p.Fixed | ForEach-Object { ($_ -split ' · ', 2)[-1] })
        $score = $p.Now; $first = $p.First
    }
    else {
        $all = @(@($script:LastChecks) + @($script:LastAlerts) | Where-Object { $_ })
        $rows = @($all | Where-Object State -ne 'ok'); $fixed = @()
        $score = Get-HealthScore $all; $first = $score
    }
    $balance = try { Get-InterventionBalance } catch { Write-Log "Bilan avant / après non calculé : $($_.Exception.Message)" 'WARN'; $null }
    if ($balance -and -not $script:DiagResults.Count) {
        # Sans diagnostic : santé avant / après tirée du contrôle du poste (pas de point de départ connu = pas de ligne).
        $balance.Rows = @($balance.Rows | Where-Object Label -ne 'Santé du poste')
    }
    @{ Pc = $env:COMPUTERNAME; Date = Get-Date; Ticket = $script:TicketNumber; Problem = Get-DiagProblemText
       Balance = if ($balance) { $balance.Rows } else { @() }
       Score = $score; First = $first; Done = $done; Fixed = $fixed
       Remaining = @($rows | Where-Object { -not (Test-ScoreExempt $_) } | ForEach-Object { [pscustomobject]@{ Label = $_.Label; Detail = $_.Detail; State = $_.State } }) }
}

function Export-ClientHandover {
    if (-not $script:DiagResults.Count -and -not @($script:LastChecks | Where-Object { $_ }).Count) { Show-Toast 'Lancer d''abord le contrôle du poste ou une analyse' 'info'; return }
    $file = Join-Path $LogDir ('Remise_{0}_{1:yyyyMMdd_HHmm}.html' -f $env:COMPUTERNAME, (Get-Date))
    try {
        [IO.File]::WriteAllText($file, (ConvertTo-ClientHandoverHtml (Get-ClientHandoverData)), (New-Object Text.UTF8Encoding $true))
        Write-Log "Page de remise au client : $file"
        $pdf = try { ConvertTo-PdfFile $file } catch { Write-Log "PDF de la page client non créé : $($_.Exception.Message)" 'WARN'; $null }
        if (-not $script:TroubleQuiet -and -not $SelfTest) { Start-Process $(if ($pdf) { $pdf } else { $file }) }
        $file
    }
    catch { Write-Log "Page de remise au client impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Page pour le client impossible (voir le journal)' 'err' }
}
#endregion
