#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Status', 'Build', 'Apply', 'Restore')]
    [string]$Mode = 'Status',
    [string]$ManifestPath,
    [string]$GamePath,
    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($GamePath)) {
    $GamePath = Join-Path $PSScriptRoot 'DetroitBecomeHuman.exe'
}
if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
    $ManifestPath = Join-Path $PSScriptRoot 'camera-sway.manifest.json'
}

function Get-BytesSHA256([byte[]]$Bytes) {
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($algorithm.ComputeHash($Bytes))).Replace('-', '')
    }
    finally { $algorithm.Dispose() }
}

function Get-PathSHA256([string]$Path) {
    $stream = [System.IO.File]::OpenRead($Path)
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($algorithm.ComputeHash($stream))).Replace('-', '')
    }
    finally { $algorithm.Dispose(); $stream.Dispose() }
}

function Convert-HexBytes([string]$Hex, [string]$Label) {
    $compact = $Hex -replace '\s', ''
    if ($compact -notmatch '\A(?:[0-9a-fA-F]{2})+\z') {
        throw "$Label must contain a nonempty, even number of hexadecimal digits."
    }
    $bytes = New-Object byte[] ($compact.Length / 2)
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        $bytes[$i] = [Convert]::ToByte($compact.Substring($i * 2, 2), 16)
    }
    return ,$bytes
}

function Read-Manifest([string]$Path) {
    if (-not [System.IO.File]::Exists($Path)) { throw "Manifest not found: $Path" }
    $document = [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json
    foreach ($key in @('schemaVersion', 'originalSHA256', 'patchedSHA256', 'patches')) {
        if ($null -eq $document -or $null -eq $document.PSObject.Properties[$key]) {
            throw "Manifest is missing '$key'."
        }
    }
    if ($document.schemaVersion -ne 1) { throw 'Only manifest schemaVersion 1 is supported.' }
    foreach ($key in @('originalSHA256', 'patchedSHA256')) {
        if ([string]$document.$key -notmatch '\A[0-9a-fA-F]{64}\z') {
            throw "Manifest $key must be a complete SHA-256 hash."
        }
    }
    if ($document.originalSHA256 -eq $document.patchedSHA256) {
        throw 'Original and patched hashes must be different.'
    }
    if ($null -eq $document.patches -or @($document.patches).Count -eq 0) {
        throw 'Manifest must contain at least one verified patch.'
    }

    $parsed = New-Object 'System.Collections.Generic.List[object]'
    $index = 0
    foreach ($item in @($document.patches)) {
        foreach ($key in @('offset', 'before', 'after')) {
            if ($null -eq $item -or $null -eq $item.PSObject.Properties[$key]) {
                throw "Patch $index is missing '$key'."
            }
        }
        $offsetText = [string]$item.offset
        [long]$offset = 0
        if ($offsetText -match '\A0x[0-9a-fA-F]+\z') {
            $offset = [Convert]::ToInt64($offsetText.Substring(2), 16)
        }
        elseif ($offsetText -match '\A[0-9]+\z') {
            $offset = [long]::Parse($offsetText, [Globalization.CultureInfo]::InvariantCulture)
        }
        else { throw "Patch $index offset must be a nonnegative integer or a 0x hexadecimal string." }
        if ($offset -lt 0) { throw "Patch $index offset is out of range." }
        $before = Convert-HexBytes ([string]$item.before) "Patch $index before"
        $after = Convert-HexBytes ([string]$item.after) "Patch $index after"
        if ($before.Length -ne $after.Length) { throw "Patch $index changes file length." }
        if (([BitConverter]::ToString($before)) -eq ([BitConverter]::ToString($after))) {
            throw "Patch $index does not change any bytes."
        }
        if ($offset -gt ([long]::MaxValue - $before.Length)) {
            throw "Patch $index offset is out of range."
        }
        $parsed.Add([pscustomobject]@{ Offset = $offset; Before = $before; After = $after; Index = $index })
        $index++
    }
    $ordered = @($parsed | Sort-Object Offset)
    [long]$previousEnd = -1
    foreach ($item in $ordered) {
        if ($item.Offset -lt $previousEnd) { throw 'Manifest patches overlap.' }
        $previousEnd = $item.Offset + $item.Before.Length
    }
    return [pscustomobject]@{
        OriginalSHA256 = ([string]$document.originalSHA256).ToUpperInvariant()
        PatchedSHA256 = ([string]$document.patchedSHA256).ToUpperInvariant()
        Patches = $ordered
    }
}

function Get-PatchedBytes([byte[]]$Original, $Manifest) {
    $result = [byte[]]$Original.Clone()
    foreach ($item in $Manifest.Patches) {
        if ($item.Before.Length -gt $result.Length -or $item.Offset -gt ($result.LongLength - $item.Before.Length)) {
            throw "Patch $($item.Index) is outside the file."
        }
        for ($i = 0; $i -lt $item.Before.Length; $i++) {
            if ($result[$item.Offset + $i] -ne $item.Before[$i]) {
                throw ('Patch {0} before bytes do not match at file offset 0x{1:X}.' -f $item.Index, ($item.Offset + $i))
            }
        }
        [Array]::Copy($item.After, 0, $result, $item.Offset, $item.After.Length)
    }
    if ((Get-BytesSHA256 $result) -ne $Manifest.PatchedSHA256) {
        throw 'Patched hash does not match the manifest; no game file has been replaced.'
    }
    return ,$result
}

function Assert-NoGameProcess([string]$Path) {
    $processName = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    $running = @(Get-Process -Name $processName -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        throw "Close '$processName' before replacing the file. No process will be stopped by this script."
    }
}

function Write-NewVerifiedFile([string]$Path, [byte[]]$Bytes, [string]$ExpectedSHA256) {
    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $stream.Write($Bytes, 0, $Bytes.Length)
        $stream.Flush($true)
    }
    finally { $stream.Dispose() }
    if ((Get-PathSHA256 $Path) -ne $ExpectedSHA256) { throw "Written file failed SHA-256 verification: $Path" }
}

function Publish-VerifiedFile([string]$Destination, [byte[]]$Bytes, [string]$ExpectedSHA256, [string]$CurrentSHA256) {
    $directory = [System.IO.Path]::GetDirectoryName($Destination)
    if (-not [System.IO.Directory]::Exists($directory)) { throw "Destination directory does not exist: $directory" }
    $stageName = '.' + [System.IO.Path]::GetFileName($Destination) + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    $stagePath = Join-Path $directory $stageName
    try {
        Write-NewVerifiedFile $stagePath $Bytes $ExpectedSHA256
        if ([string]::IsNullOrEmpty($CurrentSHA256)) {
            # File.Move fails if the destination exists. Build never overwrites an existing file.
            [System.IO.File]::Move($stagePath, $Destination)
        }
        else {
            Assert-NoGameProcess $Destination
            if ((Get-PathSHA256 $Destination) -ne $CurrentSHA256) {
                throw 'The game file changed during preparation; replacement was cancelled.'
            }
            # The verified stage is on the same volume. No remove-then-rename window is used.
            [System.IO.File]::Replace($stagePath, $Destination, [System.Management.Automation.Language.NullString]::Value)
        }
        if ((Get-PathSHA256 $Destination) -ne $ExpectedSHA256) {
            throw "Final file failed SHA-256 verification: $Destination. Preserve the original backup."
        }
    }
    finally {
        if ([System.IO.File]::Exists($stagePath)) { [System.IO.File]::Delete($stagePath) }
    }
}

try {
    $resolvedGamePath = [System.IO.Path]::GetFullPath($GamePath)
    $resolvedManifestPath = [System.IO.Path]::GetFullPath($ManifestPath)
    $manifest = Read-Manifest $resolvedManifestPath
    if (-not [System.IO.File]::Exists($resolvedGamePath)) { throw "Game file not found: $resolvedGamePath" }
    $source = [System.IO.File]::ReadAllBytes($resolvedGamePath)
    $currentHash = Get-BytesSHA256 $source
    $backupPath = $resolvedGamePath + '.camera-sway.original.bak'
    $isOriginal = $currentHash -eq $manifest.OriginalSHA256
    $isPatched = $currentHash -eq $manifest.PatchedSHA256
    if (-not $isOriginal -and -not $isPatched) {
        throw "Unsupported or modified game file. SHA-256: $currentHash. No file will be replaced."
    }
    if ([System.IO.File]::Exists($backupPath) -and (Get-PathSHA256 $backupPath) -ne $manifest.OriginalSHA256) {
        throw "Existing backup is not the expected original. Preserve and inspect it: $backupPath"
    }

    switch ($Mode) {
        'Status' {
            if ($isOriginal) { Write-Host 'State: ORIGINAL (supported, not patched).' }
            else { Write-Host 'State: PATCHED (matches the exact expected patch).' }
            Write-Host "Game: $resolvedGamePath"
            Write-Host "SHA-256: $currentHash"
            if ([System.IO.File]::Exists($backupPath)) { Write-Host "Verified original backup: $backupPath" }
            else { Write-Host 'Original backup: not present.' }
        }
        'Build' {
            if (-not $isOriginal) { throw 'Build requires the original file as GamePath; the current file is already patched.' }
            if ([string]::IsNullOrWhiteSpace($OutputPath)) {
                $OutputPath = Join-Path $PSScriptRoot ([System.IO.Path]::GetFileNameWithoutExtension($resolvedGamePath) + '.no-camera-sway.exe')
            }
            $resolvedOutputPath = [System.IO.Path]::GetFullPath($OutputPath)
            if ([System.IO.File]::Exists($resolvedOutputPath) -or [System.IO.Directory]::Exists($resolvedOutputPath)) {
                throw "Build output already exists; choose a new OutputPath: $resolvedOutputPath"
            }
            $patched = Get-PatchedBytes $source $manifest
            Publish-VerifiedFile $resolvedOutputPath $patched $manifest.PatchedSHA256 ''
            Write-Host "Built and verified a new file: $resolvedOutputPath"
            Write-Host 'The source game file was not modified.'
        }
        'Apply' {
            if ($isPatched) {
                Write-Host 'Already patched; no files were changed.'
                break
            }
            Assert-NoGameProcess $resolvedGamePath
            $patched = Get-PatchedBytes $source $manifest
            if (-not [System.IO.File]::Exists($backupPath)) {
                Write-NewVerifiedFile $backupPath $source $manifest.OriginalSHA256
            }
            if ((Get-PathSHA256 $backupPath) -ne $manifest.OriginalSHA256) { throw 'Original backup verification failed.' }
            Publish-VerifiedFile $resolvedGamePath $patched $manifest.PatchedSHA256 $manifest.OriginalSHA256
            Write-Host 'Patch applied and SHA-256 verified.'
            Write-Host "Verified original backup: $backupPath"
        }
        'Restore' {
            if ($isOriginal) {
                Write-Host 'Already original; no files were changed.'
                break
            }
            Assert-NoGameProcess $resolvedGamePath
            if (-not [System.IO.File]::Exists($backupPath)) { throw "Original backup is missing: $backupPath" }
            $original = [System.IO.File]::ReadAllBytes($backupPath)
            if ((Get-BytesSHA256 $original) -ne $manifest.OriginalSHA256) { throw 'Original backup verification failed.' }
            Publish-VerifiedFile $resolvedGamePath $original $manifest.OriginalSHA256 $manifest.PatchedSHA256
            Write-Host 'Original game file restored and SHA-256 verified. The backup was retained.'
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
    exit 1
}
