<#
.SYNOPSIS
  Publish a new GuildNotes release in one command.
.EXAMPLE
  .\release.ps1 -Version 1.3.0-beta.2 -Notes "Added X","Fixed Y"
  Bumps the version in GuildNotes.lua, GuildNotes.toc and README.md, adds a CHANGELOG entry,
  commits, pushes, then tags v1.3.0-beta.2 so GitHub builds the release zip.
#>
param(
	[Parameter(Mandatory = $true)][string]$Version,
	[string[]]$Notes
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git is not installed or not on PATH.' }

function ParseVersion($value) {
	$match = [regex]::Match($value, '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$')
	if (-not $match.Success) { throw "Invalid version '$value'; use a version such as 1.3.0-beta.2." }
	$pre = $match.Groups[4].Value
	foreach ($part in ($pre -split '\.')) {
		if ($part -match '^0\d+$') { throw "Numeric prerelease identifiers must not start with zero: '$value'." }
	}
	return @{ Core = [version]("$($match.Groups[1].Value).$($match.Groups[2].Value).$($match.Groups[3].Value)"); Pre = $pre }
}

function CompareVersion($left, $right) {
	$a = ParseVersion $left
	$b = ParseVersion $right
	$cmp = $a.Core.CompareTo($b.Core)
	if ($cmp -ne 0) { return $cmp }
	if (-not $a.Pre -and -not $b.Pre) { return 0 }
	if (-not $a.Pre) { return 1 }
	if (-not $b.Pre) { return -1 }
	$aa = $a.Pre -split '\.'
	$bb = $b.Pre -split '\.'
	for ($i = 0; $i -lt [Math]::Max($aa.Count, $bb.Count); $i++) {
		if ($i -ge $aa.Count) { return -1 }
		if ($i -ge $bb.Count) { return 1 }
		$x, $y = $aa[$i], $bb[$i]
		if ($x -ceq $y) { continue }
		$xn = $x -match '^\d+$'
		$yn = $y -match '^\d+$'
		if ($xn -and $yn -and $x.Length -ne $y.Length) { return $x.Length.CompareTo($y.Length) }
		if ($xn -and -not $yn) { return -1 }
		if ($yn -and -not $xn) { return 1 }
		return [string]::CompareOrdinal($x, $y)
	}
	return 0
}

function ReadText($path) { [IO.File]::ReadAllText((Join-Path $PSScriptRoot $path)) }
function WriteText($path, $text) {
	[IO.File]::WriteAllText((Join-Path $PSScriptRoot $path), $text, (New-Object Text.UTF8Encoding($false)))
}

$lua = ReadText 'GuildNotes.lua'
if ($lua -notmatch 'local VERSION = "([^"]+)"') { throw 'Could not find VERSION in GuildNotes.lua.' }
$current = $Matches[1]
# the same version is allowed so a run that failed after editing the files can be repeated
if ((CompareVersion $Version $current) -lt 0) { throw "New version $Version must be higher than the current $current." }
$resume = $Version -ceq $current

if (git tag --list "v$Version") { throw "Tag v$Version already exists." }

if (-not $resume) {
	if (-not $Notes) {
		$line = Read-Host 'What changed? (one line)'
		if ([string]::IsNullOrWhiteSpace($line)) { throw 'Release notes are required.' }
		$Notes = @($line)
	}

	WriteText 'GuildNotes.lua' ($lua -replace 'local VERSION = "[^"]+"', "local VERSION = `"$Version`"")
	WriteText 'GuildNotes.toc' ((ReadText 'GuildNotes.toc') -replace '(?m)^## Version: .*$', "## Version: $Version")
	WriteText 'README.md' ((ReadText 'README.md') -replace '(?m)^# GuildNotes \d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?', "# GuildNotes $Version")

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
