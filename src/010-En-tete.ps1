<#
    XPhare
    Analyse le dossier du script (C:\Utilitaires) et ses sous-dossiers, puis propose
    d'installer ce qui y est trouvé : logiciels (.exe/.msi), pilotes (.inf),
    scripts (.ps1/.cmd/.bat), raccourcis (.url/.lnk) et favoris Chrome (.html).

    Lancer via XPhare.cmd. Fonctionne avec le compte actuel ;
    le badge d'état en haut de la fenêtre permet de relancer en administrateur.

    IMPORTANT : ce fichier doit rester encodé en « UTF-8 avec BOM », sinon Windows
    PowerShell 5.1 lit mal les accents et le script ne démarre plus.
#>

# Fenêtre noire du lanceur (XPhare.cmd lance PowerShell dans sa propre console) cachée dès le départ :
# seule la fenêtre de l'outil reste visible. Réaffichée sur une erreur grave (trap ci-dessous), pour que le message
# et la pause du lanceur restent visibles au lieu d'attendre dans une fenêtre cachée.
$ConsoleWindow = [IntPtr]::Zero
# Fonctions Windows déclarées en mémoire, sans compilation C# : Add-Type compilait à chaque lancement (0,15 s de plus
# avant l'affichage). Chaque méthode : @(dll, nom, type renvoyé, @(types des paramètres)).
function New-NativeApi([string]$Name, [object[]]$Methods) {
    $ab = [AppDomain]::CurrentDomain.DefineDynamicAssembly((New-Object Reflection.AssemblyName $Name), 'Run')
    $tb = $ab.DefineDynamicModule($Name).DefineType($Name, 'Public, Class, Sealed')
    foreach ($m in $Methods) {
        $mb = $tb.DefinePInvokeMethod($m[1], $m[0], 'Public, Static, PinvokeImpl', 'Standard', $m[2], [Type[]]@($m[3]), 'Winapi', 'Auto')
        $mb.SetImplementationFlags('PreserveSig')   # code d'erreur renvoyé tel quel, comme [DllImport]
    }
    $tb.CreateType()
}
try {
    $ConsoleApi = New-NativeApi 'XPhare.ConsoleWin' @(
        , @('kernel32.dll', 'GetConsoleWindow', [IntPtr], @())
        , @('user32.dll', 'ShowWindow', [bool], @([IntPtr], [int])))
    $ConsoleWindow = $ConsoleApi::GetConsoleWindow()
    if ($ConsoleWindow -ne [IntPtr]::Zero) { [void]$ConsoleApi::ShowWindow($ConsoleWindow, 0) }   # SW_HIDE
} catch { }
function Show-ConsoleWindow { if ($ConsoleWindow -ne [IntPtr]::Zero) { try { [void]$ConsoleApi::ShowWindow($ConsoleWindow, 5) } catch { } } }   # SW_SHOW
trap { Show-ConsoleWindow; break }

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$IsAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
# -Panier : relancé en administrateur avec le panier préparé dans la session (voir Start-ElevatedBasket).
$LaunchArgs = @($args)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

