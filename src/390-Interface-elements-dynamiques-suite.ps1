
# Ajoute un élément au contenu avec son animation d'apparition.
function Add-AnimatedContent($Element) {
    [void]$ContentPanel.Children.Add($Element)
    Start-Entrance $Element $script:EntranceIndex
    $script:EntranceIndex++
}
#endregion

