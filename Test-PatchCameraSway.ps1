#requires -Version 5.1
[CmdletBinding()]
param([string]$ReportPath)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($ReportPath)) {
    $ReportPath = Join-Path $PSScriptRoot 'test-results.json'
}
$patcher = Join-Path $PSScriptRoot 'Patch-CameraSway.ps1'
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$tempParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$testRoot = Join-Path $tempParent ('DBH-camera-patch-tests-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($testRoot)
$results = New-Object 'System.Collections.Generic.List[object]'

function Hash-Bytes([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '') }
    finally { $sha.Dispose() }
}
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Assert-Bytes([string]$Path, [byte[]]$Expected) {
    Assert-True ([IO.File]::Exists($Path)) "Expected file is missing: $Path"
    Assert-True ((Hash-Bytes ([IO.File]::ReadAllBytes($Path))) -eq (Hash-Bytes $Expected)) "Unexpected file contents: $Path"
}
function Save-Manifest($Manifest, [string]$Path) {
    [IO.File]::WriteAllText($Path, ($Manifest | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
}
function Run-Patcher([string]$Mode, [string]$Game, [string]$Manifest, [string]$Output = '') {
    $arguments = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $patcher,
        '-Mode', $Mode, '-GamePath', $Game, '-ManifestPath', $Manifest)
    if ($Output) { $arguments += @('-OutputPath', $Output) }
    $savedPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $outputText = @(& $windowsPowerShell @arguments 2>&1 | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
        $code = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $savedPreference }
    return [pscustomobject]@{ ExitCode = $code; Output = $outputText }
}
function Expect-Run([string]$Name, [string]$Mode, [string]$Game, [string]$Manifest, [bool]$Success, [string]$Output = '', [string]$MessagePattern = '') {
    $result = Run-Patcher $Mode $Game $Manifest $Output
    Assert-True (($result.ExitCode -eq 0) -eq $Success) "$Name returned $($result.ExitCode): $($result.Output)"
    if ($MessagePattern) { Assert-True ($result.Output -match $MessagePattern) "$Name failed to report expected reason: $($result.Output)" }
    $results.Add([pscustomobject]@{ name = $Name; passed = $true; exitCode = $result.ExitCode })
    Write-Host "PASS: $Name"
}

try {
    $original = [byte[]](0..255)
    $expected = [byte[]]$original.Clone()
    $expected[16] = 0x90; $expected[17] = 0x91; $expected[255] = 0
    $manifest = [pscustomobject]@{
        schemaVersion = 1
        originalSHA256 = Hash-Bytes $original
        patchedSHA256 = Hash-Bytes $expected
        patches = @(
            [pscustomobject]@{ offset = '0x10'; before = '10 11'; after = '90 91' },
            [pscustomobject]@{ offset = 255; before = 'FF'; after = '00' }
        )
    }
    $manifestPath = Join-Path $testRoot 'manifest.json'
    $game = Join-Path $testRoot 'synthetic-game.exe'
    $backup = $game + '.camera-sway.original.bak'
    $built = Join-Path $testRoot 'built.exe'
    Save-Manifest $manifest $manifestPath
    [IO.File]::WriteAllBytes($game, $original)

    Expect-Run 'Status recognizes original' 'Status' $game $manifestPath $true '' 'ORIGINAL'
    Expect-Run 'Build creates exact patched bytes' 'Build' $game $manifestPath $true $built
    Assert-Bytes $built $expected
    Assert-Bytes $game $original
    Assert-True (-not [IO.File]::Exists($backup)) 'Build unexpectedly created a backup.'
    Expect-Run 'Build refuses existing output' 'Build' $game $manifestPath $false $built 'already exists'
    Assert-Bytes $built $expected
    Assert-Bytes $game $original

    Expect-Run 'Apply replaces atomically and backs up' 'Apply' $game $manifestPath $true
    Assert-Bytes $game $expected
    Assert-Bytes $backup $original
    Expect-Run 'Status recognizes patched' 'Status' $game $manifestPath $true '' 'PATCHED'
    Expect-Run 'Apply is idempotent' 'Apply' $game $manifestPath $true '' 'Already patched'
    Assert-Bytes $game $expected
    Assert-Bytes $backup $original
    Expect-Run 'Restore returns exact original' 'Restore' $game $manifestPath $true
    Assert-Bytes $game $original
    Assert-Bytes $backup $original
    Expect-Run 'Restore is idempotent' 'Restore' $game $manifestPath $true '' 'Already original'
    Assert-Bytes $game $original

    $unknown = [byte[]]$original.Clone(); $unknown[0] = 9
    [IO.File]::WriteAllBytes($game, $unknown)
    foreach ($mode in @('Status', 'Build', 'Apply', 'Restore')) {
        Expect-Run "Unknown version refused by $mode" $mode $game $manifestPath $false (Join-Path $testRoot 'unknown-output.exe') 'Unsupported or modified'
        Assert-Bytes $game $unknown
        Assert-Bytes $backup $original
    }
    Assert-True (-not [IO.File]::Exists((Join-Path $testRoot 'unknown-output.exe'))) 'Unknown-version Build created output.'
    [IO.File]::WriteAllBytes($game, $original)

    $invalidManifestPath = Join-Path $testRoot 'invalid.json'
    $bad = $manifest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $bad.patches[0].before = '11 11'
    Save-Manifest $bad $invalidManifestPath
    Expect-Run 'Wrong before bytes refuse mutation' 'Apply' $game $invalidManifestPath $false '' 'before bytes do not match'
    Assert-Bytes $game $original

    $bad = $manifest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $bad.patchedSHA256 = ('A' * 64)
    Save-Manifest $bad $invalidManifestPath
    Expect-Run 'Wrong output hash refuses mutation' 'Apply' $game $invalidManifestPath $false '' 'Patched hash does not match'
    Assert-Bytes $game $original

    $bad = $manifest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $bad.patches[1].offset = 17
    Save-Manifest $bad $invalidManifestPath
    Expect-Run 'Overlapping patches refused' 'Apply' $game $invalidManifestPath $false '' 'overlap'
    Assert-Bytes $game $original

    $bad = $manifest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $bad.patches[1].offset = 256
    Save-Manifest $bad $invalidManifestPath
    Expect-Run 'Out of bounds patch refused' 'Apply' $game $invalidManifestPath $false '' 'outside the file'
    Assert-Bytes $game $original

    $bad = $manifest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $bad.patches[1].after = '00 00'
    Save-Manifest $bad $invalidManifestPath
    Expect-Run 'Unequal patch lengths refused' 'Apply' $game $invalidManifestPath $false '' 'changes file length'
    Assert-Bytes $game $original

    [IO.File]::WriteAllBytes($backup, $unknown)
    Expect-Run 'Apply refuses unknown existing backup' 'Apply' $game $manifestPath $false '' 'backup is not the expected original'
    Assert-Bytes $game $original
    Assert-Bytes $backup $unknown
    [IO.File]::WriteAllBytes($game, $expected)
    Expect-Run 'Restore refuses unknown backup' 'Restore' $game $manifestPath $false '' 'backup is not the expected original'
    Assert-Bytes $game $expected
    Assert-Bytes $backup $unknown
    [IO.File]::Delete($backup)
    Expect-Run 'Restore refuses missing backup' 'Restore' $game $manifestPath $false '' 'backup is missing'
    Assert-Bytes $game $expected

    $processFixture = Join-Path $testRoot 'powershell.exe'
    [IO.File]::WriteAllBytes($processFixture, $original)
    Expect-Run 'Running matching process prevents Apply' 'Apply' $processFixture $manifestPath $false '' "Close 'powershell'"
    Assert-Bytes $processFixture $original
    Assert-True (-not [IO.File]::Exists($processFixture + '.camera-sway.original.bak')) 'Running-process refusal created a backup.'
    [IO.File]::WriteAllBytes($processFixture, $expected)
    [IO.File]::WriteAllBytes($processFixture + '.camera-sway.original.bak', $original)
    Expect-Run 'Running matching process prevents Restore' 'Restore' $processFixture $manifestPath $false '' "Close 'powershell'"
    Assert-Bytes $processFixture $expected

    [IO.File]::WriteAllBytes($game, $original)
    [IO.File]::WriteAllBytes($backup, $original)
    $lockedGame = [IO.File]::Open($game, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        Expect-Run 'Replacement failure preserves original and backup' 'Apply' $game $manifestPath $false '' 'Replace'
        Assert-Bytes $game $original
        Assert-Bytes $backup $original
    }
    finally { $lockedGame.Dispose() }

    Assert-True (@(Get-ChildItem -LiteralPath $testRoot -Filter '*.tmp' -Force).Count -eq 0) 'Temporary stage files were left behind.'
    # Test the distributable's default path without touching an installed game.
    $portableRoot = Join-Path $testRoot 'portable'
    [void][IO.Directory]::CreateDirectory($portableRoot)
    $portablePatcher = Join-Path $portableRoot 'Patch-CameraSway.ps1'
    [IO.File]::Copy($patcher, $portablePatcher)
    [IO.File]::WriteAllBytes((Join-Path $portableRoot 'DetroitBecomeHuman.exe'), $original)
    Save-Manifest $manifest (Join-Path $portableRoot 'camera-sway.manifest.json')
    $portableOutput = @(& $windowsPowerShell -NoLogo -NoProfile -ExecutionPolicy Bypass -File $portablePatcher -Mode Status 2>&1 | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
    $portableExitCode = $LASTEXITCODE
    Assert-True ($portableExitCode -eq 0 -and $portableOutput -match 'State: ORIGINAL') "Portable default path failed: $portableOutput"
    Assert-True ($portableOutput.Contains((Join-Path $portableRoot 'DetroitBecomeHuman.exe'))) 'Default path did not resolve beside the patcher.'
    $results.Add([pscustomobject]@{ name = 'Default path resolves next to script'; passed = $true; exitCode = $portableExitCode })
    Write-Host 'PASS: Default path resolves next to script'
    $report = [pscustomobject]@{
        description = 'Synthetic fixture tests only. No game was launched, attached, or modified.'
        interpreter = $windowsPowerShell
        testedAtUTC = [DateTime]::UtcNow.ToString('o')
        count = $results.Count
        allPassed = $true
        cases = @($results.ToArray())
    }
    Save-Manifest $report ([IO.Path]::GetFullPath($ReportPath))
    Write-Host "All $($results.Count) synthetic fixture tests passed under Windows PowerShell 5.1."
}
finally {
    $resolvedTestRoot = [IO.Path]::GetFullPath($testRoot)
    $expectedParent = $tempParent.TrimEnd('\')
    if ([IO.Path]::GetDirectoryName($resolvedTestRoot).TrimEnd('\') -ne $expectedParent -or
        [IO.Path]::GetFileName($resolvedTestRoot) -notmatch '\ADBH-camera-patch-tests-[0-9a-f]{32}\z') {
        throw "Refusing cleanup outside the unique test directory: $resolvedTestRoot"
    }
    Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
}
