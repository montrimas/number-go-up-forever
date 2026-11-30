<#
.SYNOPSIS
  Builds the Forever Run Log HTML report from your SavedVariables and opens it.

.DESCRIPTION
  WoW writes ForeverRunLog.lua into WTF\Account\<ACCOUNT>\SavedVariables when
  you log out (or /reload). This script copies that data into report.html and
  opens it in your browser.

  With -Watch it keeps running and rebuilds + opens the report every time the
  file changes, so the report pops up right after you log out.

.EXAMPLE
  .\build-report.ps1
  .\build-report.ps1 -Watch
  .\build-report.ps1 -WowPath "D:\Games\World of Warcraft"
#>
param(
  [string]$WowPath,
  [switch]$Watch,
  [switch]$NoOpen,
  [string]$OutFile = (Join-Path $env:LOCALAPPDATA "ForeverRunLog\report.html")
)

$ErrorActionPreference = "Stop"
$template = Join-Path $PSScriptRoot "report.html"
$svName = "ForeverRunLog.lua"

function Find-WowPath {
  if ($WowPath) { return $WowPath }
  $candidates = @(
    "${env:ProgramFiles(x86)}\World of Warcraft",
    "$env:ProgramFiles\World of Warcraft",
    "C:\World of Warcraft", "D:\World of Warcraft", "E:\World of Warcraft",
    "C:\Games\World of Warcraft", "D:\Games\World of Warcraft"
  )
  # Battle.net records the install folder in the registry
  foreach ($key in @("HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft",
                     "HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft")) {
    try {
      $p = (Get-ItemProperty -Path $key -ErrorAction Stop).InstallPath
      if ($p) { $candidates = @((Split-Path ($p.TrimEnd('\')) -Parent)) + $candidates }
    } catch {}
  }
  foreach ($c in $candidates) {
    if ($c -and (Test-Path (Join-Path $c "_forever_"))) { return $c }
  }
  throw "Could not find World of Warcraft with a _forever_ folder. Run again with -WowPath ""<your World of Warcraft folder>""."
}

$wow = Find-WowPath
$accountRoot = Join-Path $wow "_forever_\WTF\Account"
if (-not (Test-Path $accountRoot)) { throw "No WTF\Account folder under $wow\_forever_. Log in once with the addon enabled." }

function Get-SvFiles {
  Get-ChildItem -Path $accountRoot -Directory |
    ForEach-Object { Join-Path $_.FullName "SavedVariables\$svName" } |
    Where-Object { Test-Path $_ }
}

function Build-Report {
  $files = @(Get-SvFiles)
  if ($files.Count -eq 0) {
    Write-Host "No $svName yet. Log out of the game once with the addon enabled." -ForegroundColor Yellow
    return $false
  }
  $entries = foreach ($f in $files) {
    $account = Split-Path (Split-Path (Split-Path $f -Parent) -Parent) -Leaf
    # WoW may still be writing; retry a few times
    $text = $null
    for ($i = 0; $i -lt 5 -and $null -eq $text; $i++) {
      try { $text = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) } catch { Start-Sleep -Milliseconds 400 }
    }
    [pscustomobject]@{ account = $account; name = $svName; text = $text }
  }
  $json = ConvertTo-Json -InputObject @($entries) -Depth 3 -Compress
  $json = $json -replace '</', '<\/'   # never close the <script> tag early
  $built = (Get-Date).ToString("o")
  $inject = "window.RUNLOG_FILES = $json; window.RUNLOG_BUILT = ""$built"";"

  $html = [IO.File]::ReadAllText($template, [Text.Encoding]::UTF8)
  $html = $html.Replace("/*__RUNLOG_DATA__*/", $inject)
  $dir = Split-Path $OutFile -Parent
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
  [IO.File]::WriteAllText($OutFile, $html, (New-Object Text.UTF8Encoding $false))
  Write-Host ("{0:HH:mm:ss}  report updated -> {1}" -f (Get-Date), $OutFile) -ForegroundColor Green
  return $true
}

function Open-Report { if (-not $NoOpen) { Start-Process $OutFile } }

if (Build-Report) { Open-Report }

if ($Watch) {
  Write-Host "Watching $accountRoot for $svName changes. Log out in game to update. Ctrl+C to stop."
  $watcher = New-Object IO.FileSystemWatcher $accountRoot, $svName
  $watcher.IncludeSubdirectories = $true
  $watcher.NotifyFilter = [IO.NotifyFilters]'LastWrite, FileName, Size'
  $watcher.EnableRaisingEvents = $true
  $lastBuild = Get-Date
  try {
    while ($true) {
      $evt = $watcher.WaitForChanged([IO.WatcherChangeTypes]::All, 1000)
      if ($evt.TimedOut) { continue }
      # WoW writes the file in several steps; wait until it settles
      Start-Sleep -Seconds 2
      if (((Get-Date) - $lastBuild).TotalSeconds -lt 5) { continue }
      $lastBuild = Get-Date
      if (Build-Report) { Open-Report }
    }
  } finally {
    $watcher.Dispose()
  }
}
