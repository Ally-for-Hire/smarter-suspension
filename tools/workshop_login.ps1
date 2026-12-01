# Saves a Steam login for the Workshop upload workflow (.github/workflows/workshop.yml) as GitHub repository secrets.
# Run it on your own PC with the GitHub CLI signed in (gh auth login):
#     powershell -ExecutionPolicy Bypass -File tools/workshop_login.ps1 -SteamUser <steam ACCOUNT name>
# -SteamUser is the name you type on Steam's sign-in screen, not your profile name (Steam > your name > Account details
# shows it as "<name>'s account").
# It downloads Valve's SteamCMD into a new temporary folder and starts it. Type your password and Steam Guard code into
# SteamCMD when it asks: this script never sees them. Then it stores STEAM_USERNAME and STEAM_VDF (SteamCMD's saved
# login, base64) with `gh secret set` and deletes the folder. Run it again if the workflow says the login expired.
# If no login gets saved it lists what SteamCMD wrote (file names and checks only, never their contents).
param(
	[Parameter(Mandatory = $true)][string]$SteamUser,
	[string]$Repo = ""
)
$ErrorActionPreference = "Stop"

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw "Install the GitHub CLI (gh) and run 'gh auth login' first." }
if (-not $Repo) { $Repo = (gh repo view --json nameWithOwner -q .nameWithOwner) }
if (-not $Repo) { throw "Run this inside the repository folder, or pass -Repo owner/name." }

$dir = Join-Path ([IO.Path]::GetTempPath()) ("steamcmd_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $dir | Out-Null
try {
	$zip = Join-Path $dir "steamcmd.zip"
	Invoke-WebRequest "https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip" -OutFile $zip -UseBasicParsing
	Expand-Archive $zip -DestinationPath $dir
	$exe = Join-Path $dir "steamcmd.exe"

	Write-Host "Updating SteamCMD (its first run downloads the rest of it)..."
	& $exe +quit | Out-Host

	Write-Host ""
	Write-Host "Logging in as $SteamUser (your Steam ACCOUNT name, the one you sign in with)."
	Write-Host "Type your password, then the Steam Guard code from your email or the Steam app when SteamCMD asks."
	Write-Host "Wait for 'Waiting for user info...OK' before SteamCMD closes."
	& $exe +login $SteamUser +quit
	$loginExit = $LASTEXITCODE

	$vdf = Join-Path $dir "config\config.vdf"
	$hasVdf = Test-Path $vdf
	$text = if ($hasVdf) { [IO.File]::ReadAllText($vdf) } else { "" }
	$hasUser = $text -match ('"' + [regex]::Escape($SteamUser) + '"') # -match ignores case, as Steam does
	$hasToken = $text -match '"ConnectCache"\s*\{\s*"[^"]+"\s*"[^"]{20,}"'
	if (-not $hasUser) { # the token check is only reported: its place in config.vdf may differ between SteamCMD versions
		Write-Host ""
		Write-Host "No saved login found. What SteamCMD wrote:" -ForegroundColor Yellow
		Write-Host ("  steamcmd exit code: {0}" -f $loginExit)
		Write-Host ("  config\config.vdf exists: {0}; names the account: {1}; holds a saved login token: {2}" -f $hasVdf, $hasUser, $hasToken)
		Get-ChildItem $dir -Recurse -Filter *.vdf -ErrorAction SilentlyContinue | ForEach-Object {
			$t = [IO.File]::ReadAllText($_.FullName)
			Write-Host ("  {0} ({1} bytes) names the account: {2}" -f $_.FullName.Substring($dir.Length + 1), $_.Length, ($t -match ('"' + [regex]::Escape($SteamUser) + '"')))
		}
		Write-Host ""
		Write-Host "Usual causes:" -ForegroundColor Yellow
		Write-Host "  * -SteamUser was the profile name, not the account name you sign in with (Steam > Account details)."
		Write-Host "  * The sign-in did not finish: wrong password, an old Steam Guard code, or SteamCMD closed before"
		Write-Host "    'Waiting for user info...OK'. Scroll up for a 'FAILED' line, it says why."
		throw "SteamCMD saved no login for $SteamUser. Fix the cause above and run the script again."
	}
	$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($vdf))

	gh secret set STEAM_USERNAME --repo $Repo --body $SteamUser
	if ($LASTEXITCODE -ne 0) { throw "gh could not set STEAM_USERNAME on $Repo." }
	gh secret set STEAM_VDF --repo $Repo --body $b64
	if ($LASTEXITCODE -ne 0) { throw "gh could not set STEAM_VDF on $Repo." }
	Write-Host ""
	Write-Host "Saved STEAM_USERNAME and STEAM_VDF on $Repo. The Workshop upload workflow can log in now."
}
finally {
	Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue
}
