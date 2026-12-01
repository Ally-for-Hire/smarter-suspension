# Saves a Steam login for the Workshop upload workflow (.github/workflows/workshop.yml) as GitHub repository secrets.
# Run it on your own PC with the GitHub CLI signed in (gh auth login):
#     powershell -ExecutionPolicy Bypass -File tools/workshop_login.ps1 -SteamUser <steam login name>
# It downloads Valve's SteamCMD into a new temporary folder and starts it. Type your password and Steam Guard code into
# SteamCMD when it asks: this script never sees them. Then it stores STEAM_USERNAME and STEAM_VDF (SteamCMD's saved
# login, base64) with `gh secret set` and deletes the folder. Run it again if the workflow says the login expired.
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
	Write-Host "Logging in as $SteamUser. Type your password and Steam Guard code into SteamCMD when it asks."
	& $exe +login $SteamUser +quit

	$vdf = Join-Path $dir "config\config.vdf"
	if (-not (Test-Path $vdf) -or -not (Select-String -Path $vdf -SimpleMatch "`"$SteamUser`"" -Quiet)) {
		throw "SteamCMD saved no login for $SteamUser. Did the login succeed? Run the script again."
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
