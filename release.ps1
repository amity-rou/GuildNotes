<#
.SYNOPSIS
  Publish a new GuildNotes release in one command.
.EXAMPLE
  .\release.ps1 -Version 1.3.0 -Notes "Added X","Fixed Y"
  Bumps the version in GuildNotes.lua, GuildNotes.toc and README.md, adds a CHANGELOG entry,
  commits, pushes, then tags v1.3.0 so GitHub builds the release zip.
#>
param(
	[Parameter(Mandatory = $true)][string]$Version,
	[string[]]$Notes
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version must look like 1.2.3 (got '$Version')." }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git is not installed or not on PATH.' }

function ReadText($path) { [IO.File]::ReadAllText((Join-Path $PSScriptRoot $path)) }
function WriteText($path, $text) {
	[IO.File]::WriteAllText((Join-Path $PSScriptRoot $path), $text, (New-Object Text.UTF8Encoding($false)))
}

$lua = ReadText 'GuildNotes.lua'
if ($lua -notmatch 'local VERSION = "(\d+\.\d+\.\d+)"') { throw 'Could not find VERSION in GuildNotes.lua.' }
$current = $Matches[1]
# the same version is allowed so a run that failed after editing the files can be repeated
if ([version]$Version -lt [version]$current) { throw "New version $Version must be higher than the current $current." }
$resume = $Version -eq $current

if (git tag --list "v$Version") { throw "Tag v$Version already exists." }

if (-not $resume) {
	if (-not $Notes) {
		$line = Read-Host 'What changed? (one line)'
		if ([string]::IsNullOrWhiteSpace($line)) { throw 'Release notes are required.' }
		$Notes = @($line)
	}

	WriteText 'GuildNotes.lua' ($lua -replace 'local VERSION = "\d+\.\d+\.\d+"', "local VERSION = `"$Version`"")
	WriteText 'GuildNotes.toc' ((ReadText 'GuildNotes.toc') -replace '(?m)^## Version: .*$', "## Version: $Version")
	WriteText 'README.md' ((ReadText 'README.md') -replace '(?m)^# GuildNotes \d+\.\d+\.\d+', "# GuildNotes $Version")

	$entry = "## $Version`n" + (($Notes | ForEach-Object { "- $_" }) -join "`n") + "`n`n"
	$log = ReadText 'CHANGELOG.md'
	WriteText 'CHANGELOG.md' ([regex]'(?m)^## ').Replace($log, ($entry -replace '\$', '$$$$') + '## ', 1)
}

# native commands don't honour $ErrorActionPreference, so stop on any failure
function Invoke-Git { & git @args; if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed." } }
Invoke-Git add -A
Invoke-Git commit -m "Release $Version"
Invoke-Git push
Invoke-Git tag "v$Version"
Invoke-Git push origin "v$Version"

Write-Host "Released v$Version. Watch the build under your repository's Actions tab." -ForegroundColor Green
