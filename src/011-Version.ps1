#region Version publiée
# Numéro de la version publiée sur GitHub (aaaa.mm.jj, puis .2, .3… pour une deuxième version le même jour).
# Changé seulement par Publier.ps1, jamais à la main : il est comparé à celui du manifeste en ligne.
$ReleaseVersion = '2026.12.08.7'
# Manifeste de la dernière version publiée (numéro, fichier, empreinte SHA-256), écrit par Publier.ps1.
# Le catalogue peut en donner un autre (Réglage;MiseAJour;https://…) ou couper la vérification (Réglage;MiseAJour;Non).
$UpdateManifestUrl = 'https://raw.githubusercontent.com/aymeric1824-dot/XPhare/main/version.json'
#endregion
