[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]     $File,
    [Parameter(Mandatory=$true)][string[]]   $Old,
    [Parameter(Mandatory=$true)][string[]]   $New,
    [string] $Filter   = '',
    [string] $LlvmPath = 'e:\clang',
    [string] $RepoRoot = '',
    [switch] $DryRun,
    [switch] $NoTest,
    [switch] $Summary,
    [switch] $KeepBackup
)
$ErrorActionPreference = 'Stop'

function LineOf([string]$t, [int]$i) {
    $n = 1; for ($k = 0; $k -lt $i; $k++) { if ($t[$k] -eq [char]10) { $n++ } }; $n
}

if (-not $RepoRoot) { $RepoRoot = (Get-Location).Path }
$path = if ([IO.Path]::IsPathRooted($File)) { $File } else { Join-Path $RepoRoot $File }
if (-not (Test-Path -LiteralPath $path)) { Write-Host "no such file: $path" -ForegroundColor Red; exit 2 }

$text = [IO.File]::ReadAllText($path)
$nl   = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
$oldT = $Old -join $nl
$newT = $New -join $nl
$oh   = [regex]::Matches($text, [regex]::Escape($oldT))
$nh   = [regex]::Matches($text, [regex]::Escape($newT))

if ($oh.Count -eq 0 -and $nh.Count -gt 0) {
    Write-Host "already patched, skip edit" -ForegroundColor Yellow; $patched = $false
}
elseif ($oh.Count -eq 0) {
    Write-Host "ANCHOR NOT FOUND in $path" -ForegroundColor Red
    Write-Host ("    " + $Old[0]); exit 3
}
elseif ($oh.Count -gt 1) {
    Write-Host "ANCHOR NOT UNIQUE: $($oh.Count) hits" -ForegroundColor Red
    foreach ($m in $oh) { Write-Host ("    line " + (LineOf $text $m.Index)) }; exit 4
}
else {
    $at = $oh[0].Index
    Write-Host ("anchor ok: 1 hit at line " + (LineOf $text $at)) -ForegroundColor Green
    if ($DryRun) {
        Write-Host "--- would replace ---" -ForegroundColor Cyan
        $Old | ForEach-Object { Write-Host ("  - " + $_) -ForegroundColor DarkRed }
        $New | ForEach-Object { Write-Host ("  + " + $_) -ForegroundColor DarkGreen }
        exit 0
    }
    $bak = $path + '.patchbak'
    [IO.File]::Copy($path, $bak, $true)
    [IO.File]::WriteAllText($path, $text.Substring(0, $at) + $newT + $text.Substring($at + $oldT.Length), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "patched: $path" -ForegroundColor Green; $patched = $true
}

if ($NoTest) {
    if ($patched -and -not $KeepBackup) { Remove-Item -LiteralPath ($path + '.patchbak') -Force }
    exit 0
}

Push-Location $RepoRoot
try {
    $za = @('build','test',"-Dllvm-path=$LlvmPath")
    if ($Filter)  { $za += "-Dtest-filter=$Filter" }
    if ($Summary) { $za += '--summary'; $za += 'all' }
    $out  = (& zig @za 2>&1 | Out-String)
    $code = $LASTEXITCODE
} finally { Pop-Location }

if ($code -ne 0) {
    Write-Host "TESTS FAILED (exit $code)" -ForegroundColor Red
    ($out -split "`r?`n") | Where-Object { $_ -match 'error:|failed|panic' } |
        Select-Object -First 40 | ForEach-Object { Write-Host ("  " + $_) -ForegroundColor Red }
    if ($patched) {
        [IO.File]::Copy($path + '.patchbak', $path, $true)
        Write-Host "rolled back: $path" -ForegroundColor Yellow
    }
    exit 1
}

Write-Host "tests passed" -ForegroundColor Green
if ($Summary) { ($out -split "`r?`n") | Where-Object { $_ -match 'steps succeeded' } | ForEach-Object { Write-Host ("  " + $_) } }
if ($patched -and -not $KeepBackup) { Remove-Item -LiteralPath ($path + '.patchbak') -Force }

Push-Location $RepoRoot
try {
    Write-Host "--- git diff --stat ---" -ForegroundColor Cyan; git diff --stat
    Write-Host "--- git diff $File ---" -ForegroundColor Cyan; git diff -- $File
} finally { Pop-Location }
exit 0