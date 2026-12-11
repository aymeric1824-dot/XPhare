#region Interface - éléments dynamiques
$IconFont = 'Segoe Fluent Icons, Segoe MDL2 Assets'
$TypeIcons = @{ Setup = 'E896'; Web = 'E774'; Driver = 'E950'; Script = 'E943'; Shortcut = 'E71B'; Bookmarks = 'E734'; System = 'E713' }

# Descriptif affiché au survol d'une tuile : ce que fait l'option, ce qu'elle change, à quoi faire attention.
$ItemHelp = @{
    # Poste
    Rename       = 'Donne un nouveau nom au PC (15 caractères : lettres, chiffres, tirets). Le nom est demandé au lancement. Pris en compte après le redémarrage.'
    Domain       = "Joint le PC au domaine Active Directory du client. Le nom du domaine et un compte autorisé sont demandés au lancement. Le PC doit être sur le réseau du client, avec son DNS. Redémarrage requis."
    LocalUser    = "Crée un compte local pour le client, sans droits d'administration (groupe Utilisateurs). Prénom, nom, identifiant, mot de passe et options du compte sont demandés au lancement."
    Power        = "Le PC ne se met plus en veille ni en veille prolongée quand il est branché sur secteur. Sur batterie, rien ne change."
    Rdp          = "Autorise les connexions Bureau à distance sur ce PC et ouvre le pare-feu Windows pour elles. Impossible sur Windows Famille."
    FastBoot     = "Désactive le démarrage rapide : un arrêt devient un vrai arrêt. Évite des soucis de pilotes, de mises à jour en attente et de double démarrage."
    TimeSync     = "Resynchronise immédiatement l'horloge du PC sur le serveur de temps. Utile si l'heure est fausse (certificats, connexion au domaine)."
    Extensions   = "Affiche les extensions des fichiers dans l'Explorateur (.pdf, .exe…) pour le compte connecté. Aide à repérer les pièces jointes douteuses."
    # Mises à jour
    Update       = "Recherche, télécharge et installe les mises à jour Windows proposées d'office (sécurité, cumulatives, pilotes). Les mises à jour facultatives et les préversions sont ignorées. Peut être long ; un redémarrage est souvent demandé."
    OemUpdate    = "Met à jour BIOS, pilotes et micrologiciels avec l'outil du constructeur (HP Image Assistant, Dell Command Update, Lenovo System Update). Pour HP, l'outil est téléchargé chez HP s'il n'est pas sur le poste (ou placer hp-hpia-*.exe dans le dossier des utilitaires, pour un poste sans Internet)."
    AppsUpdate   = "Met à jour tous les logiciels installés connus de winget (Chrome, 7-Zip, Adobe…) et lance la mise à jour des applications du Microsoft Store."
    DataBackup   = "Copie les données du compte de la session ouverte vers un disque externe, une clé ou un partage réseau : dossiers personnels (fichiers seulement en ligne de OneDrive ignorés), favoris Chrome, Edge et Firefox, signatures et PST Outlook, listes des logiciels, imprimantes et lecteurs réseau, Wi-Fi en option. Contenu et dossier demandés au lancement ; la place libre est vérifiée avant."
    Privacy      = "Réglages de confidentialité pour tous les comptes (stratégies) : télémétrie au minimum, pas d'identifiant de publicité ni d'historique d'activités, pas d'envoi de la saisie… Copilot, presse-papiers et localisation en option. Annulables : Diagnostic › Annuler la dernière correction."
    WmiRepair    = "Vérifie le dépôt WMI, le récupère s'il est incohérent, le réinitialise en dernier recours. Pour les inventaires, scripts et logiciels qui n'arrivent plus à lire les informations du système."
    # Nettoyage et réparation
    Bloat        = "Désinstalle les applications préinstallées inutiles (Xbox, Solitaire, Clipchamp…), pour tous les comptes et les futurs comptes. La liste est proposée au lancement, à cocher."
    Uninstall    = "Désinstalle des logiciels classiques : antivirus d'essai, outils constructeur, Office en version d'essai… La liste des logiciels installés est proposée au lancement. En silence quand c'est possible."
    # Serveur
    IeEsc        = "Désactive la sécurité renforcée d'Internet Explorer pour les administrateurs (téléchargements et sites d'administration bloqués sinon). Les utilisateurs gardent la protection. Pris en compte à la prochaine ouverture de session."
    HighPerf     = 'Active le mode d''alimentation « Performances élevées » : le processeur reste à pleine vitesse (recommandé pour un serveur, surtout SQL et Bureau à distance).'
    RdpNla       = 'Active le Bureau à distance en exigeant l''authentification réseau (NLA) avant l''ouverture de session : protège contre les attaques sur l''écran de connexion. Ouvre le pare-feu pour RDP.'
    TimeSource   = 'Règle la source d''heure selon le rôle : le contrôleur principal (PDC) et un serveur hors domaine prennent l''heure de fr.pool.ntp.org ; les autres serveurs du domaine suivent le domaine. Kerberos refuse les connexions au-delà de 5 minutes d''écart.'
    ServerFeatures = 'Liste complète des rôles et fonctionnalités de Windows Server, avec recherche : cocher pour ajouter (outils d''administration compris), décocher pour retirer. Un retrait est confirmé à part. Redémarrage signalé s''il est nécessaire.'
    ServerServices = 'Démarrage des services : les changements conseillés sont déjà réglés (services indispensables désactivés, Spouleur sur un contrôleur sans imprimante partagée, services inutiles sur un serveur), tous les autres au choix. Les services vitaux ne peuvent pas être désactivés.'
    AdNewUser    = 'Crée un utilisateur du domaine : prénom, nom, identifiant, mot de passe provisoire (à changer à la première connexion par défaut), unité d''organisation et groupes choisis dans des listes.'
    AdResetPassword = 'Donne un nouveau mot de passe provisoire à un compte du domaine, à changer à la connexion suivante, et le déverrouille.'
    AdUnlock     = 'Liste les comptes du domaine verrouillés après trop de mots de passe faux et les déverrouille (le mot de passe ne change pas).'
    AdEnable     = 'Réactive des comptes désactivés (par exemple par la purge des comptes inactifs) ou désactive des comptes. Ni l''Administrateur intégré, ni krbtgt, ni le compte en cours ne sont proposés.'
    OldProfiles  = "Supprime les profils (dossier et données) des comptes qui ne se connectent plus. La date affichée est la dernière ouverture ou fermeture de session enregistrée par Windows, pas une date de fichier. Le compte Windows lui-même n'est pas supprimé. Irréversible : sauvegarder avant."
    Repair       = "Vérifie et répare l'image Windows (DISM, avec Windows Update comme source), puis les fichiers système (SFC). 10 à 30 minutes, arrêté au bout d'une heure par étape."
    CleanTemp    = "Supprime les fichiers temporaires du compte et de Windows, et le cache de Windows Update. Libère de la place. Fait en toute fin de panier."
    # Icônes du bureau
    IconPC       = "Affiche l'icône « Ce PC » sur le bureau du compte connecté."
    IconUser     = "Affiche l'icône du dossier personnel de l'utilisateur sur le bureau du compte connecté."
    IconNetwork  = "Affiche l'icône « Réseau » sur le bureau du compte connecté."
    IconBin      = "Affiche la Corbeille sur le bureau du compte connecté."
    IconPanel    = "Affiche l'icône du Panneau de configuration sur le bureau du compte connecté."
    # Barre des tâches, menu Démarrer
    Taskbar      = "Épingle ou retire des applications de la barre des tâches, dans l'ordre choisi, et règle la recherche, la vue des tâches et l'alignement. Choix au lancement, appliqué en fin de panier (redémarre l'Explorateur)."
    StartMenu    = "Règle le menu Démarrer : recommandations, épingles d'après un modèle, et le même menu pour les futurs comptes. Choix au lancement."
    # Publicités Windows
    AdsUser      = "Coupe les suggestions et publicités de Windows pour le compte connecté : menu Démarrer, astuces, écran de verrouillage, applications sponsorisées installées d'office."
    AdsSearch    = "La recherche Windows ne montre plus de résultats web Bing ni de « temps forts » (actualités du jour) pour le compte connecté."
    AdsWidgets   = "Désactive les widgets (météo, actualités) de la barre des tâches pour tous les comptes. Effet à la prochaine ouverture de session."
    AdsNewUsers  = "Applique les mêmes réglages anti-publicité aux comptes qui seront créés plus tard sur ce PC, et bloque l'installation automatique d'applications sponsorisées."
    # Applications par défaut, navigateurs
    DefaultApps  = "Choisit le navigateur, le lecteur PDF et la messagerie par défaut : pour les nouveaux comptes, et pour le compte actuel en pilotant Paramètres à la fin du panier (poste déverrouillé, ne pas toucher la souris pendant le réglage). Le résultat est vérifié. Choix au lancement."
    Browsers     = "Règle Edge et Chrome pour tous les comptes : premier lancement sans assistant, pas d'actualités, page d'accueil… Les navigateurs afficheront « Géré par votre organisation ». Choix au lancement."
    # Logiciels Internet (les autres lignes du catalogue ont le descriptif général)
    'Google.Chrome'               = "Navigateur Google Chrome, dernière version, pour tous les comptes. Déjà installé : mis à jour. Les favoris du dossier s'importent ensuite."
    'Mozilla.Firefox.fr'          = 'Navigateur Mozilla Firefox en français, dernière version, pour tous les comptes. Déjà installé : mis à jour.'
    'Adobe.Acrobat.Reader.64-bit' = 'Lecteur PDF gratuit Adobe Acrobat Reader (64 bits), dernière version. Déjà installé : mis à jour. Pour en faire le lecteur PDF par défaut : « Applications par défaut ».'
    '7zip.7zip'                   = 'Gestionnaire d''archives 7-Zip (zip, 7z, rar…), dernière version. Ajoute « 7-Zip » au clic droit de l''Explorateur.'
    'VideoLAN.VLC'                = 'Lecteur multimédia VLC : lit presque tous les formats vidéo et audio. Dernière version, déjà installé : mis à jour.'
    Microsoft365 ="Télécharge et installe la dernière version de Microsoft 365 (Word, Excel, Outlook…) en français, 64 bits, avec l'outil officiel de Microsoft. L'abonnement et les applications sont demandés au lancement ; les versions d'essai préinstallées peuvent être retirées. Le client active Office avec son compte."
}
$TypeHelp = @{
    Setup     = "Lance l'installateur de ce logiciel. Un MSI s'installe sans redémarrage forcé ; un .exe peut afficher son propre assistant."
    Web       = "Télécharge la dernière version depuis la source officielle de l'éditeur (winget) et l'installe en silence, pour tous les comptes. Déjà installé : mis à jour."
    Driver    = "Installe tous les pilotes du dossier (fichiers .inf, sous-dossiers compris) avec pnputil."
    Script    = "Exécute ce script en tant que compte actuel."
    Shortcut  = "Copie ce raccourci sur le bureau, avec son icône."
    Bookmarks = "Ajoute ces favoris dans Google Chrome, sans créer de doublon. Le fichier de favoris existant est sauvegardé avant. Chrome est fermé au moment de l'import."
}

# Infobulle d'une tuile : nom, descriptif, détail technique, état détecté.
function New-ItemTip($Item) {
    $key = if ($Item.Type -in 'System', 'Web') { $Item.Path } else { '' }
    $help = if ($key -and $ItemHelp.ContainsKey($key)) { $ItemHelp[$key] } else { $TypeHelp[$Item.Type] }
    $tech = if ($Item.Type -in 'System', 'Web') { $Item.Desc } else { $Item.Path }
    $tip = New-Xaml @"
<StackPanel XMLNS MaxWidth="370">
  <TextBlock Text="$(ConvertTo-XmlText $Item.Name)" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6" TextWrapping="Wrap"/>
  <TextBlock Text="$(ConvertTo-XmlText $help)" Foreground="#C8C8D0" Margin="0,5,0,0" TextWrapping="Wrap" LineHeight="17"/>
  <Border Height="1" Background="#2A2A30" Margin="0,8,0,6"/>
  <TextBlock Text="$(ConvertTo-XmlText $tech)" FontFamily="Consolas" FontSize="10.5" Foreground="#7A7A84" TextWrapping="Wrap"/>
  <TextBlock Text="$(ConvertTo-XmlText "Détecté : $($Item.InstalledInfo)")" FontFamily="Consolas" FontSize="10.5" Foreground="#5FBF77" Margin="0,3,0,0" TextWrapping="Wrap"
             Visibility="$(if ($Item.InstalledInfo) { 'Visible' } else { 'Collapsed' })"/>
</StackPanel>
"@
    $tip
}

# Survol commun aux cartes : légère élévation + halo rouge.
$HoverTrigger = @'
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="BorderBrush" Value="#5A1A18"/>
          <Trigger.EnterActions><BeginStoryboard><Storyboard>
            <DoubleAnimation Storyboard.TargetProperty="RenderTransform.(TranslateTransform.Y)" To="-3" Duration="0:0:0.15"/>
          </Storyboard></BeginStoryboard></Trigger.EnterActions>
          <Trigger.ExitActions><BeginStoryboard><Storyboard>
            <DoubleAnimation Storyboard.TargetProperty="RenderTransform.(TranslateTransform.Y)" To="0" Duration="0:0:0.2"/>
          </Storyboard></BeginStoryboard></Trigger.ExitActions>
        </Trigger>
'@
# Halo rouge : calque placé sous la carte « Card », masqué hors survol. Un effet d'ombre, même invisible,
# est recalculé à chaque image : un par carte divisait la fluidité par deux.
$GlowLayer = @'
  <Border CornerRadius="8" Background="#131316" Visibility="Hidden" Opacity="0" IsHitTestVisible="False"
          RenderTransform="{Binding RenderTransform, ElementName=Card}">
    <Border.Effect><DropShadowEffect Color="#0067C0" BlurRadius="22" ShadowDepth="0" Opacity="0.4"/></Border.Effect>
    <Border.Style><Style TargetType="Border"><Style.Triggers>
      <DataTrigger Binding="{Binding IsMouseOver, ElementName=Card}" Value="True">
        <DataTrigger.EnterActions><BeginStoryboard><Storyboard>
          <ObjectAnimationUsingKeyFrames Storyboard.TargetProperty="Visibility"><DiscreteObjectKeyFrame KeyTime="0" Value="{x:Static Visibility.Visible}"/></ObjectAnimationUsingKeyFrames>
          <DoubleAnimation Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.2"/>
        </Storyboard></BeginStoryboard></DataTrigger.EnterActions>
        <DataTrigger.ExitActions><BeginStoryboard><Storyboard>
          <DoubleAnimation Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.25"/>
          <ObjectAnimationUsingKeyFrames Storyboard.TargetProperty="Visibility"><DiscreteObjectKeyFrame KeyTime="0:0:0.25" Value="{x:Static Visibility.Hidden}"/></ObjectAnimationUsingKeyFrames>
        </Storyboard></BeginStoryboard></DataTrigger.ExitActions>
      </DataTrigger>
    </Style.Triggers></Style></Border.Style>
  </Border>
'@

# Éléments répétés (tuiles, lignes du panier et des résultats) : XAML analysé une seule fois en modèle, puis copié.
# Une copie coûte environ 0,3 ms contre 6 à 10 ms pour analyser à nouveau le texte. $Xaml (bloc qui renvoie le
# XAML sans XMLNS) n'est évalué qu'à la première demande de la clé.
$XamlTemplates = @{}
function New-FromTemplate([string]$Key, [scriptblock]$Xaml) {
    if (-not $script:XamlTemplates.ContainsKey($Key)) { $script:XamlTemplates[$Key] = New-Xaml "<DataTemplate XMLNS>$(& $Xaml)</DataTemplate>" }
    $script:XamlTemplates[$Key].LoadContent()
}

# Gestionnaires des éléments répétés, créés une seule fois : convertir un bloc de script en gestionnaire coûte
# plus cher que l'élément lui-même (6 par ligne du panier). L'élément concerné est retrouvé par $s et son Tag.
$Handlers = @{
    SectionClick  = [Windows.Input.MouseButtonEventHandler] { param($s) Switch-Fold $s.Tag.Key; Update-SectionFold $s }
    SectionLoaded = [Windows.RoutedEventHandler] { param($s) Update-SectionFold $s }
    TreeTitle     = [Windows.Input.MouseButtonEventHandler] { param($s, $e) $e.Handled = $true; Switch-Fold "arbre>$($s.Header.Tag.Title)"; Update-TreeFolds }
    TipOpened   = [Windows.RoutedEventHandler] { param($s) if (-not $s.Content) { $s.Content = New-ItemTip $s.Tag } }
    CardCheck   = [Windows.RoutedEventHandler] { param($s) $s.Tag.Selected = [bool]$s.IsChecked; if ($s.IsChecked) { Start-FlyToBasket $s }; Update-Basket }
    BasketDel   = [Windows.RoutedEventHandler] { param($s) $s.Tag.Selected = $false; Update-Basket; Show-Basket }
    BasketRetry = [Windows.RoutedEventHandler] { param($s) Invoke-RunGuarded { Start-Run @($s.Tag) -Retry } }
    DiagFix     = [Windows.RoutedEventHandler] { param($s) Invoke-DiagFix $s.Tag.Fix $s.Tag.Theme $s.Tag.Arg $s.Tag.Label }
    TreeSelected   = [Windows.RoutedEventHandler] { param($s, $e) if ($e.OriginalSource -eq $s) { Set-TreeAccent $s $true } }
    TreeUnselected = [Windows.RoutedEventHandler] { param($s, $e) if ($e.OriginalSource -eq $s) { Set-TreeAccent $s $false } }
    # Glisser-déposer d'une ligne du panier : repère d'insertion au-dessus ou au-dessous de la ligne survolée.
    DragDown    = [Windows.Input.MouseButtonEventHandler] { param($s, $e) $script:DragFrom = @{ Row = $s; Point = $e.GetPosition($ContentPanel) } }
    DragMove    = [Windows.Input.MouseEventHandler] {
        param($s, $e)
        $d = $script:DragFrom
        if (-not $d -or $d.Row -ne $s -or $e.LeftButton -ne 'Pressed') { return }
        $p = $e.GetPosition($ContentPanel)
        if ([Math]::Abs($p.Y - $d.Point.Y) -lt [Windows.SystemParameters]::MinimumVerticalDragDistance -and
            [Math]::Abs($p.X - $d.Point.X) -lt [Windows.SystemParameters]::MinimumHorizontalDragDistance) { return }
        $script:DragFrom = $null
        [void][Windows.DragDrop]::DoDragDrop($s, (New-Object Windows.DataObject 'XPhareBasketRow', $s), [Windows.DragDropEffects]::Move)
    }
    DragUp      = [Windows.Input.MouseButtonEventHandler] { $script:DragFrom = $null }
    DragOver    = [Windows.DragEventHandler] {
        param($s, $e)
        $src = $e.Data.GetData('XPhareBasketRow')
        $e.Handled = $true
        if (-not $src -or $src -eq $s) { $e.Effects = 'None'; Set-DropLine $s $null; return }
        $e.Effects = 'Move'
        Set-DropLine $s ($e.GetPosition($s).Y -gt $s.ActualHeight / 2)
    }
    DragLeave   = [Windows.DragEventHandler] { param($s, $e) Set-DropLine $s $null }
    Drop        = [Windows.DragEventHandler] {
        param($s, $e)
        Set-DropLine $s $null
        $src = $e.Data.GetData('XPhareBasketRow')
        if (-not $src -or $src -eq $s) { return }
        $e.Handled = $true
        Move-BasketItem $src.Tag $s.Tag ($e.GetPosition($s).Y -gt $s.ActualHeight / 2)
    }
}

# Case cochée : une pastille rouge part de la case et file en arc vers le bouton du panier, dont la pastille
# rebondit à l'arrivée. Animation passagère sur le calque des effets, retirée une fois arrivée.
function Start-FlyToBasket($From) {
    if ($LightMode -or -not $FxLayer -or -not $From.IsVisible) { return }
    try {
        $p0 = $From.TranslatePoint((New-Object Windows.Point 9, ($From.ActualHeight / 2)), $FxLayer)
        $p1 = $BtnBasket.TranslatePoint((New-Object Windows.Point ($BtnBasket.ActualWidth / 2), ($BtnBasket.ActualHeight / 2)), $FxLayer)
    }
    catch { return }
    $dot = New-Object Windows.Shapes.Ellipse
    $dot.Width = 14; $dot.Height = 14; $dot.Fill = Get-Brush '#FF3B30'
    $glow = New-Object Windows.Media.Effects.DropShadowEffect
    $glow.Color = [Windows.Media.Color]::FromRgb(225, 6, 0); $glow.BlurRadius = 14; $glow.ShadowDepth = 0; $glow.Opacity = 0.9
    $dot.Effect = $glow
    $dot.RenderTransformOrigin = New-Object Windows.Point 0.5, 0.5
    $dot.RenderTransform = New-Object Windows.Media.ScaleTransform
    [Windows.Controls.Canvas]::SetLeft($dot, $p0.X - 7); [Windows.Controls.Canvas]::SetTop($dot, $p0.Y - 7)
    [void]$FxLayer.Children.Add($dot)
    $ms = 650
    # Arc : horizontal régulier, vertical qui part d'abord à l'opposé puis plonge vers le panier.
    $x = New-Animation ($p0.X - 7) ($p1.X - 7) $ms
    $inOut = New-Object Windows.Media.Animation.QuadraticEase; $inOut.EasingMode = 'EaseInOut'; $x.EasingFunction = $inOut
    $y = New-Animation ($p0.Y - 7) ($p1.Y - 7) $ms
    $backIn = New-Object Windows.Media.Animation.BackEase; $backIn.EasingMode = 'EaseIn'; $backIn.Amplitude = 0.3; $y.EasingFunction = $backIn
    $shrink = New-Animation 1.2 0.5 $ms
    # Arrivée : pastille retirée, badge du panier qui rebondit.
    $bounce = New-Animation 1.5 1 380
    $back = New-Object Windows.Media.Animation.BackEase; $back.EasingMode = 'EaseOut'; $bounce.EasingFunction = $back
    $layer = $FxLayer; $badge = $BasketBadge
    $x.Add_Completed({
        $layer.Children.Remove($dot)
        if ($badge.Visibility -eq 'Visible') {
            $badge.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $bounce)
            $badge.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $bounce)
        }
    }.GetNewClosure())
    $dot.BeginAnimation([Windows.Controls.Canvas]::LeftProperty, $x)
    $dot.BeginAnimation([Windows.Controls.Canvas]::TopProperty, $y)
    $dot.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $shrink)
    $dot.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $shrink)
}

# Infobulle construite à sa première ouverture seulement (sinon une par tuile à chaque affichage).
function Set-LazyItemTip($Element, $Item) {
    $tt = New-Object Windows.Controls.ToolTip
    $tt.Tag = $Item
    $tt.Add_Opened($Handlers.TipOpened)
    $Element.ToolTip = $tt
    [Windows.Controls.ToolTipService]::SetShowDuration($Element, 30000)
}

function ConvertTo-Glyph([string]$Hex) { [string][char][Convert]::ToInt32($Hex, 16) }

# Bouton icône + texte (Diagnostic : symptômes, thèmes, outils). Taille : s (outils), m (symptômes), l (thèmes).
function New-IconButton([string]$Glyph, [string]$Text, [string]$Style = 'XGhost', [string]$Size = 'l') {
    $p = @{ s = '11,6', 11, 11, '0,0,8,8'; m = '11,7', 11, 12, '0,0,8,8'; l = '14,9', 11.5, 13, '0,0,10,10' }[$Size]
    $b = New-FromTemplate "Btn$Style$Size" { @"
<Button Style="{DynamicResource $Style}" Padding="$($p[0])" FontSize="$($p[1])" Margin="$($p[3])">
  <StackPanel Orientation="Horizontal"><TextBlock Name="Glyph" FontFamily="$IconFont" FontSize="$($p[2])" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Name="Label" VerticalAlignment="Center"/></StackPanel>
</Button>
"@ }
    $b.FindName('Glyph').Text = ConvertTo-Glyph $Glyph
    $b.FindName('Label').Text = $Text
    $b
}

# Titre d'une partie de page. Flèche : replie ce qui suit, jusqu'au titre suivant (choix gardé). -NoFold : sans flèche.
function New-SectionHeader([string]$Num, [string]$Label, [string]$Glyph, [switch]$NoFold) {
    $h = New-Xaml @"
<Grid XMLNS Margin="0,10,0,12">
  <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <TextBlock Name="SectionArrow" Grid.Column="3" FontFamily="$IconFont" FontSize="13" Foreground="#C8C8CE" Margin="0,2,16,0" VerticalAlignment="Center" ToolTip="Replier ou déplier" Visibility="$(if ($NoFold) { 'Collapsed' } else { 'Visible' })"/>
  <TextBlock Text="$Num" FontFamily="Consolas" FontWeight="Bold" FontSize="13" Foreground="#0067C0" VerticalAlignment="Center"/>
  <TextBlock Grid.Column="1" Text="&#x$Glyph;" FontFamily="$IconFont" FontSize="15" Foreground="#0067C0" Margin="14,0,0,0" VerticalAlignment="Center"/>
  <TextBlock Grid.Column="2" Text="$(ConvertTo-XmlText $Label)" FontSize="17" FontWeight="Bold" Foreground="#F4F4F6" Margin="10,0,16,0" VerticalAlignment="Center"/>
  <Border Name="Line" Grid.Column="4" Height="1" VerticalAlignment="Center" RenderTransformOrigin="0,0.5">
    <Border.RenderTransform><ScaleTransform/></Border.RenderTransform>
    <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#0067C0" Offset="0"/><GradientStop Color="#4A4A52" Offset="0.12"/><GradientStop Color="#004A4A52" Offset="1"/></LinearGradientBrush></Border.Background>
  </Border>
</Grid>
"@
    # Le trait se dessine de gauche à droite à l'apparition du titre.
    if (-not $LightMode) { $h.FindName('Line').RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (New-Animation 0 1 650 120 -Ease)) }
    if (-not $NoFold) {
        $h.Background = [Windows.Media.Brushes]::Transparent   # tout le titre cliquable
        $h.Cursor = 'Hand'
        # Titre sans nombres ni état (« Sécurité · 3 à voir · 16:22 » → « Sécurité ») : même partie d'une analyse à l'autre.
        $h.Tag = @{ Section = $true; Key = "partie>$($script:View)>$((($Label -split ' · ')[0] -replace '\d+', '').Trim())"; Arrow = $h.FindName('SectionArrow'); Hidden = New-Object System.Collections.ArrayList }
        $h.Add_MouseLeftButtonUp($Handlers.SectionClick)
        $h.Add_Loaded($Handlers.SectionLoaded)
        Update-SectionFold $h
    }
    $h
}

function Update-SectionFold($Header) {
    $st = $Header.Tag
    $folded = (Get-CollapsedGroups).ContainsKey($st.Key)
    $st.Arrow.Text = [string][char]$(if ($folded) { 0xE76C } else { 0xE70D })
    $panel = $Header.Parent
    if ($panel -isnot [Windows.Controls.Panel]) { return }
    for ($i = $panel.Children.IndexOf($Header) + 1; $i -lt $panel.Children.Count; $i++) {
        $c = $panel.Children[$i]
        if ($c.Tag -is [hashtable] -and ($c.Tag.Section -or $c.Tag.CheckAll)) { break }   # titre suivant
        # Seuls les éléments repliés ici sont rouverts (un élément masqué pour une autre raison le reste).
        if ($folded -and "$($c.Visibility)" -eq 'Visible') { [void]$st.Hidden.Add($c); $c.Visibility = 'Collapsed' }
        elseif (-not $folded -and $st.Hidden.Contains($c)) { $c.Visibility = 'Visible' }
    }
    if (-not $folded) { $st.Hidden.Clear() }
}
# Toutes les parties de la page affichée.
function Update-SectionFolds {
    foreach ($p in @($ContentPanel) + @($ContentPanel.Children | Where-Object { $_ -is [Windows.Controls.StackPanel] })) {
        foreach ($c in @($p.Children)) { if ($c.Tag -is [hashtable] -and $c.Tag.Section) { Update-SectionFold $c } }
    }
}
function Switch-Fold([string]$Key) {
    $groups = Get-CollapsedGroups
    if ($groups.ContainsKey($Key)) { $groups.Remove($Key) } else { $groups[$Key] = $true }
    Save-CollapsedGroups
}

# Groupes d'un dossier repliés (« dossier>groupe »), mémorisés pour le compte comme la vue compacte.
function Get-CollapsedGroups {
    if ($null -eq $script:CollapsedGroups) {
        $script:CollapsedGroups = @{}
        # Autotest : sans les choix du compte, et sans les changer.
        if ($SelfTest) { return $script:CollapsedGroups }
        foreach ($k in @((Get-ItemProperty $ViewPrefKey -ErrorAction SilentlyContinue).GroupesReplies)) { if ($k) { $script:CollapsedGroups[$k] = $true } }
    }
    $script:CollapsedGroups
}
function Save-CollapsedGroups {
    if ($SelfTest) { return }
    try {
        if (-not (Test-Path $ViewPrefKey)) { New-Item -Path $ViewPrefKey -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty $ViewPrefKey GroupesReplies ([string[]]@($script:CollapsedGroups.Keys)) -Type MultiString -ErrorAction Stop
    }
    catch { }
}

# En-tête d'un groupe de tuiles : nombre de cochés, « Tout cocher / Tout décocher » pour ce seul groupe, et repli
# de son contenu (clic sur l'en-tête). $Body : grille des tuiles du groupe.
function New-GroupHeader([string]$Num, [string]$Label, [string]$Glyph, $Items, $Body, [string]$Key) {
    $hdr = New-SectionHeader $Num $Label $Glyph -NoFold
    $hdr.Background = [Windows.Media.Brushes]::Transparent   # tout l'en-tête cliquable
    $hdr.Cursor = 'Hand'
    $col = New-Object Windows.Controls.ColumnDefinition
    $col.Width = [Windows.GridLength]::Auto
    [void]$hdr.ColumnDefinitions.Add($col)
    $tools = New-Xaml @"
<StackPanel XMLNS Orientation="Horizontal" VerticalAlignment="Center" Margin="14,0,12,0">
  <TextBlock Name="Count" FontFamily="Consolas" FontSize="10.5" Foreground="#5C5C66" VerticalAlignment="Center" Margin="0,0,14,0"/>
  <Border Name="CheckAll" CornerRadius="9" Padding="9,3" Background="#1C1C21" Cursor="Hand" Margin="0,0,10,0" VerticalAlignment="Center">
    <TextBlock Name="CheckText" FontFamily="Consolas" FontSize="10.5" Foreground="#C8C8CE"/>
  </Border>
  <TextBlock Name="Fold" FontFamily="$IconFont" FontSize="12" Foreground="#9A9AA3" VerticalAlignment="Center" ToolTip="Replier ou déplier ce groupe"/>
</StackPanel>
"@
    [Windows.Controls.Grid]::SetColumn($tools, 5)
    [void]$hdr.Children.Add($tools)
    $state = @{ Items = @($Items); Body = $Body; Key = $Key; Count = $tools.FindName('Count'); CheckAll = $tools.FindName('CheckAll'); CheckText = $tools.FindName('CheckText'); Fold = $tools.FindName('Fold') }
    $hdr.Tag = $state
    $state.CheckAll.Tag = $state
    $state.CheckAll.Add_MouseEnter({ param($s) $s.Background = Get-Brush '#3A0E0C' })
    $state.CheckAll.Add_MouseLeave({ param($s) $s.Background = Get-Brush '#1C1C21' })
    $state.CheckAll.Add_MouseLeftButtonUp({
        param($s, $e)
        $e.Handled = $true   # pas de repli
        $st = $s.Tag
        $all = -not @($st.Items | Where-Object { -not $_.Selected }).Count
        foreach ($i in $st.Items) { $i.Selected = -not $all }
        foreach ($card in $st.Body.Children) { $c = $card.FindName('Chk'); if ($c) { $c.IsChecked = [bool]$c.Tag.Selected } }
        Update-Basket
    })
    $hdr.Add_MouseLeftButtonUp({
        param($s)
        $st = $s.Tag
        $groups = Get-CollapsedGroups
        if ($groups.ContainsKey($st.Key)) { $groups.Remove($st.Key) } else { $groups[$st.Key] = $true }
        Save-CollapsedGroups
        Update-GroupHeader $st
    })
    Update-GroupHeader $state
    [void]$script:GroupHeaders.Add($state)
    $hdr
}

function Update-GroupHeader($State) {
    $sel = @($State.Items | Where-Object Selected).Count
    $State.Count.Text = "$sel/$($State.Items.Count) coché(s)"
    $State.Count.Foreground = Get-Brush $(if ($sel) { '#FF6A60' } else { '#5C5C66' })
    $State.CheckText.Text = if ($sel -eq $State.Items.Count) { 'Tout décocher' } else { 'Tout cocher' }
    $folded = (Get-CollapsedGroups).ContainsKey($State.Key)
    $State.Body.Visibility = if ($folded) { 'Collapsed' } else { 'Visible' }
    $State.Fold.Text = [string][char]$(if ($folded) { 0xE76C } else { 0xE70D })
}
$GroupHeaders = New-Object System.Collections.ArrayList

function New-TreeItem($Node) {
    $glyph = if ($Node.Path -eq '::check') { 'E9D5' } elseif ($Node.Path -eq '::diag') { 'E9D9' } elseif ($Node.Path -eq '::aide') { 'E897' } elseif ($Node.Path -eq '::histo') { 'E81C' } elseif ($Node.Path -eq '::server') { 'E968' } elseif ($Node.Path -eq '::poste') { 'E7F8' } elseif ($Node.Path -like '::manage:*') { $ManageViews[$Node.Path.Substring(9)].Glyph } elseif ($Node -eq $script:SystemNode) { 'E713' } elseif ($Node -eq $script:WebNode) { 'E774' } elseif (-not $Node.Parent) { 'E80F' } else { 'E8B7' }
    $hdr = New-Xaml @"
<StackPanel XMLNS Orientation="Horizontal" Margin="0,4,0,4">
  <StackPanel.RenderTransform><TranslateTransform/></StackPanel.RenderTransform>
  <Border Name="Accent" Width="3" Height="15" CornerRadius="1.5" Background="#0067C0" Margin="0,0,8,0" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
    <Border.RenderTransform><ScaleTransform ScaleY="0"/></Border.RenderTransform>
    <Border.Effect><DropShadowEffect Color="#0067C0" BlurRadius="8" ShadowDepth="0" Opacity="0.8"/></Border.Effect>
  </Border>
  <TextBlock Name="Glyph" Text="&#x$glyph;" FontFamily="$IconFont" FontSize="13" Foreground="#9A9AA3" Margin="0,0,9,0" VerticalAlignment="Center"/>
  <TextBlock Name="Mark" Text="■" Foreground="#0067C0" FontSize="9" Margin="0,0,6,0" VerticalAlignment="Center" Visibility="Collapsed"/>
  <TextBlock Text="$(ConvertTo-XmlText $Node.Name)" FontFamily="Consolas" FontSize="12" Foreground="#F4F4F6" VerticalAlignment="Center"/>
  <Border Name="CountBox" CornerRadius="8" Background="#1E1E23" Padding="7,1" Margin="9,0,0,0" VerticalAlignment="Center">
    <TextBlock Name="Count" Text="$($Node.Total)" FontFamily="Consolas" FontSize="10" Foreground="#7A7A84"/>
  </Border>
</StackPanel>
"@
    $Node.Mark = $hdr.FindName('Mark')
    $Node.CountText = $hdr.FindName('Count')
    $Node.CountBox = $hdr.FindName('CountBox')
    $tvi = New-Object Windows.Controls.TreeViewItem
    $tvi.Header = $hdr
    $tvi.Tag = $Node
    $tvi.ToolTip = if ($Node.Path -like '::manage:*') { "$($ManageViews[$Node.Path.Substring(9)].Intro)" } elseif ($Node.Path -in '::poste', '::server') { "État du $(if ($Node.Path -eq '::server') { 'serveur' } else { 'poste' }) en un coup d'œil, outils d'administration" } elseif ($Node.Path -eq '::check') { 'Vérifications de fin de préparation' } elseif ($Node.Path -eq '::aide') { 'Guide de l''outil et solutions aux problèmes courants (F1)' } elseif ($Node.Path -eq '::histo') { 'Interventions passées (fiches de la clé) et statistiques' } elseif ($Node.Path -eq '::diag') { 'Analyse d''un problème signalé : stabilité, performance, réseau, bureautique, sécurité' } elseif ($Node -eq $script:SystemNode) { 'Réglages Windows intégrés' } elseif ($Node -eq $script:WebNode) { 'Téléchargés depuis la source officielle au lancement' } else { $Node.Path }
    $Node.TreeItem = $tvi
    # Sélection : barre rouge qui grandit, icône en rouge et léger décalage ; inverse à la désélection.
    $tvi.Add_Selected($Handlers.TreeSelected)
    $tvi.Add_Unselected($Handlers.TreeUnselected)
    foreach ($k in $Node.Children) { [void]$tvi.Items.Add((New-TreeItem $k)) }
    $tvi
}

# Titre de section de l'arborescence (ANALYSER, SUIVI…) : ni sélectionnable au clic, ni au clavier.
function New-TreeTitle([string]$Text) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Text; $t.FontFamily = 'Consolas'; $t.FontSize = 9.5; $t.FontWeight = 'Bold'; $t.Margin = '0,12,0,2'
    $t.Foreground = Get-Brush '#5C5C66'
    $tvi = New-Object Windows.Controls.TreeViewItem
    $arrow = New-Object Windows.Controls.TextBlock
    $arrow.FontFamily = $IconFont; $arrow.FontSize = 9; $arrow.Margin = '8,12,0,2'; $arrow.VerticalAlignment = 'Center'; $arrow.Foreground = Get-Brush '#9A9AA3'
    $line = New-Object Windows.Controls.StackPanel
    $line.Orientation = 'Horizontal'; $line.Background = [Windows.Media.Brushes]::Transparent; $line.Cursor = 'Hand'; $line.ToolTip = 'Replier ou déplier'
    [void]$line.Children.Add($t); [void]$line.Children.Add($arrow)
    $line.Tag = @{ Title = $Text; Arrow = $arrow }
    $tvi.Header = $line
    $tvi.Focusable = $false
    $tvi.Add_PreviewMouseLeftButtonDown($Handlers.TreeTitle)
    $tvi
}
# Sections de l'arborescence repliées (flèche de leur titre) : choix gardé.
function Update-TreeFolds {
    $folded = $false
    foreach ($i in $Tree.Items) {
        $h = $i.Header.Tag
        if ($h -is [hashtable] -and $h.Title) {
            $folded = (Get-CollapsedGroups).ContainsKey("arbre>$($h.Title)")
            $h.Arrow.Text = [string][char]$(if ($folded) { 0xE76C } else { 0xE70D })
        }
        else { $i.Visibility = if ($folded) { 'Collapsed' } else { 'Visible' } }
    }
}

# Barre de sélection de l'arborescence (événement remonté par les parents : seul l'élément visé réagit).
function Set-TreeAccent($Item, [bool]$On) {
    $hdr = $Item.Header
    $accent = $hdr.FindName('Accent')
    # Une seule barre allumée : la sélection faite avant l'affichage de la fenêtre (vue d'ensemble à l'ouverture)
    # n'est pas toujours signalée par Windows, sa barre restait allumée à côté de la suivante.
    if ($On) {
        if ($script:AccentItem -and $script:AccentItem -ne $Item) { Set-TreeAccent $script:AccentItem $false }
        $script:AccentItem = $Item
    }
    if ($accent.Tag -eq $On) { return }   # déjà dans cet état (sélection par l'outil, signalée deux fois)
    $accent.Tag = $On
    $hdr.FindName('Glyph').Foreground = Get-Brush $(if ($On) { '#FF3B30' } else { '#9A9AA3' })
    if ($LightMode) { $accent.RenderTransform.ScaleY = [int]$On; return }
    $grow = New-Animation $(if ($On) { 0 } else { 1 }) $(if ($On) { 1 } else { 0 }) $(if ($On) { 320 } else { 160 })
    if ($On) { $back = New-Object Windows.Media.Animation.BackEase; $back.EasingMode = 'EaseOut'; $back.Amplitude = 0.5; $grow.EasingFunction = $back }
    $accent.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $grow)
    $hdr.RenderTransform.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (New-Animation $hdr.RenderTransform.X $(if ($On) { 3 } else { 0 }) 220 0 -Ease))
}

function New-ItemCard($Item, [string]$Num, [switch]$ShowWhere) {
    $desc = if ($ShowWhere) { "$($Item.Folder.Name) · $($Item.Desc)" } else { $Item.Desc }
    # Vue compacte : une ligne par élément (nom et description côte à côte), icône réduite, état à droite.
    $c = [bool]$script:Compact
    $card = New-FromTemplate "Card$c" {
    $margin = if ($c) { '0,0,10,6' } else { '0,0,12,12' }
    $pad = if ($c) { '12,7' } else { '14,12' }
    $icon = if ($c) { 24, 12, 6 } else { 34, 15, 8 }
    $text = if ($c) {
        '<TextBlock Grid.Column="1" Margin="10,0,0,0" FontSize="13" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"><Run Name="NumRun" FontFamily="Consolas" Foreground="#0067C0"/><Run Name="NameRun" FontWeight="Bold"/><Run Name="Desc" FontFamily="Consolas" FontSize="11" Foreground="#8A8A94"/></TextBlock>'
    } else {
        @"
        <StackPanel Grid.Column="1" Margin="12,0,0,0" VerticalAlignment="Center">
          <TextBlock FontSize="14" TextTrimming="CharacterEllipsis"><Run Name="NumRun" FontFamily="Consolas" Foreground="#0067C0"/><Run Name="NameRun" FontWeight="Bold"/></TextBlock>
          <TextBlock Name="Desc" Foreground="#8A8A94" FontFamily="Consolas" FontSize="11" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
"@
    }
    $staPlace = if ($c) { 'VerticalAlignment="Center" Margin="0,0,10,0"' } else { 'VerticalAlignment="Top" Margin="0,-8,12,0"' }
    @"
<Grid Margin="$margin">
$GlowLayer
  <Border Name="Card" Padding="$pad" CornerRadius="8" BorderThickness="1">
    <Border.RenderTransform><TranslateTransform/></Border.RenderTransform>
    <Border.Style>
      <Style TargetType="Border">
        <Setter Property="Background" Value="#131316"/>
        <Setter Property="BorderBrush" Value="#24242A"/>
        <Style.Triggers>
$HoverTrigger
          <DataTrigger Binding="{Binding IsChecked, ElementName=Chk}" Value="True">
            <Setter Property="BorderBrush" Value="#8A0E0A"/>
            <Setter Property="Background">
              <Setter.Value><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#2A1213" Offset="0"/><GradientStop Color="#151316" Offset="1"/></LinearGradientBrush></Setter.Value>
            </Setter>
          </DataTrigger>
        </Style.Triggers>
      </Style>
    </Border.Style>
    <CheckBox Name="Chk" Style="{DynamicResource XCheck}">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <Border Width="$($icon[0])" Height="$($icon[0])" CornerRadius="$($icon[2])" VerticalAlignment="Center">
          <Border.Style><Style TargetType="Border"><Setter Property="Background" Value="#1C1C21"/>
            <Style.Triggers><DataTrigger Binding="{Binding IsChecked, ElementName=Chk}" Value="True"><Setter Property="Background" Value="#3A0E0C"/></DataTrigger></Style.Triggers>
          </Style></Border.Style>
          <TextBlock Name="Glyph" FontFamily="$IconFont" FontSize="$($icon[1])" HorizontalAlignment="Center" VerticalAlignment="Center">
            <TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Foreground" Value="#8A8A94"/>
              <Style.Triggers><DataTrigger Binding="{Binding IsChecked, ElementName=Chk}" Value="True"><Setter Property="Foreground" Value="#FF3B30"/></DataTrigger></Style.Triggers>
            </Style></TextBlock.Style>
          </TextBlock>
        </Border>
$text
      </Grid>
    </CheckBox>
  </Border>
  <!-- Étiquette d'état posée à cheval sur le bord haut (à droite de la ligne en vue compacte) -->
  <Border Name="StaBox" CornerRadius="8" Padding="7,1" HorizontalAlignment="Right" $staPlace
          BorderBrush="#0E0E10" BorderThickness="2" Visibility="Collapsed" IsHitTestVisible="False">
    <TextBlock Name="Sta" FontFamily="Consolas" FontSize="9.5" FontWeight="Bold"/>
  </Border>
</Grid>
"@
    }
    $card.FindName('NumRun').Text = $Num
    $card.FindName('NameRun').Text = "  $($Item.Name)"
    $card.FindName('Desc').Text = if ($c) { "   $desc" } else { $desc }
    $card.FindName('Glyph').Text = ConvertTo-Glyph $TypeIcons[$Item.Type]
    Set-LazyItemTip $card $Item
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($card, 600)
    $chk = $card.FindName('Chk')
    $chk.IsChecked = $Item.Selected
    $chk.Tag = $Item
    $chk.Add_Click($Handlers.CardCheck)
    $Item.StatusText = $card.FindName('Sta')
    $Item.StatusBox = $card.FindName('StaBox')
    Set-ItemState $Item $Item.State
    $card
}

function New-FolderTile($Node) {
    $tile = New-Xaml @"
<Grid XMLNS Margin="0,0,12,12" Width="270">
$GlowLayer
  <Border Name="Card" Padding="14,12" CornerRadius="8" BorderThickness="1" Cursor="Hand">
    <Border.RenderTransform><TranslateTransform/></Border.RenderTransform>
    <Border.Style>
      <Style TargetType="Border">
        <Setter Property="Background" Value="#131316"/>
        <Setter Property="BorderBrush" Value="#24242A"/>
        <Style.Triggers>
$HoverTrigger
        </Style.Triggers>
      </Style>
    </Border.Style>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <Border Width="38" Height="38" CornerRadius="8" Background="#3A0E0C">
        <TextBlock Text="&#xE8B7;" FontFamily="$IconFont" FontSize="17" Foreground="#FF3B30" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
      <StackPanel Grid.Column="1" Margin="12,0,8,0" VerticalAlignment="Center">
        <TextBlock Text="$(ConvertTo-XmlText $Node.Name)" FontSize="14" FontWeight="Bold" Foreground="#F4F4F6" TextTrimming="CharacterEllipsis"/>
        <TextBlock Text="$($Node.Total) élément(s)" FontFamily="Consolas" FontSize="11" Foreground="#8A8A94" Margin="0,4,0,0"/>
      </StackPanel>
      <TextBlock Grid.Column="2" Text="&#xE76C;" FontFamily="$IconFont" FontSize="12" Foreground="#5C5C66" VerticalAlignment="Center"/>
    </Grid>
  </Border>
</Grid>
"@
    $tile.ToolTip = $Node.Path
    $tile.Tag = $Node
    $tile.Add_MouseLeftButtonUp({ param($s) Select-Node $s.Tag })
    $tile
}

