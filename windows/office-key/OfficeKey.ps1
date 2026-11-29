# Optional, per-user Office key workaround. Normal keyboard setup does not run this file.
param([ValidateSet('Disable', 'Restore')][string]$Action)
$ErrorActionPreference = 'Stop'

function Assert-OfficeKeySnapshot($Snapshot, [string]$ExpectedKey, [int]$KeyDepth) {
    $required = 'Version', 'Key', 'ExistingDepth', 'HadDefault', 'Kind', 'Value'
    foreach ($name in $required) {
        if ($null -eq $Snapshot -or $null -eq $Snapshot.PSObject.Properties[$name]) {
            throw "Incomplete backup (missing $name). The registry and backup were kept."
        }
    }
    if ($Snapshot.Version -isnot [int] -or $Snapshot.Version -ne 1 -or
        $Snapshot.Key -isnot [string] -or $Snapshot.Key -cne $ExpectedKey -or
        $Snapshot.ExistingDepth -isnot [int] -or $Snapshot.ExistingDepth -notin (0..$KeyDepth) -or
        $Snapshot.HadDefault -isnot [bool]) { throw 'Backup metadata is invalid. The registry and backup were kept.' }

    if (!$Snapshot.HadDefault) {
        if ($null -ne $Snapshot.Kind -or $null -ne $Snapshot.Value) { throw 'Unexpected data for an absent default.' }
        return
    }
    if ($Snapshot.ExistingDepth -ne $KeyDepth -or $Snapshot.Kind -isnot [string]) {
        throw 'Backup does not identify an existing default value.'
    }
    $value = $Snapshot.Value
    $valid = switch -CaseSensitive ($Snapshot.Kind) {
        'String'       { $value -is [string] }
        'ExpandString' { $value -is [string] }
        'Binary'       { $value -is [byte[]] }
        'None'         { $value -is [byte[]] }
        'DWord'        { $value -is [int] }
        'QWord'        { $value -is [long] }
        'MultiString'  {
            $strings = $value -is [string[]] -or $value -is [Collections.ArrayList]
            if ($strings) {
                foreach ($item in $value) { if ($item -isnot [string]) { $strings = $false; break } }
            }
            $strings
        }
        default        { $false }
    }
    if (!$valid) { throw 'Backup value and type do not agree. The registry and backup were kept.' }
}

function Set-OfficeKeyOverride {
    param($Root, [string]$Backup, [ValidateSet('Disable', 'Restore')][string]$Action)

    $parts = 'Software', 'Classes', 'ms-officeapp', 'Shell', 'Open', 'Command'
    $path = $parts -join '\'
    $key = $Root.OpenSubKey($path, $true)
    try {
        $hasDefault = $null -ne $key -and $key.GetValueNames() -contains ''
        # Empty pipeline output serializes differently from an explicit null in Windows PowerShell 5.1.
        $kind = $null
        $value = $null
        if ($hasDefault) {
            $kind = $key.GetValueKind('').ToString()
            $value = $key.GetValue('', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }

        if ($Action -eq 'Disable') {
            if (Test-Path -LiteralPath $Backup) { throw "Backup already exists. Restore first: $Backup" }
            if ($hasDefault -and ($null -eq $value -or $kind -eq 'Unknown')) {
                throw 'Unsupported default value. The registry has not been changed.'
            }
            $existingDepth = 0
            while ($existingDepth -lt $parts.Count) {
                $prefix = $parts[0..$existingDepth] -join '\'
                $parent = $Root.OpenSubKey($prefix)
                if ($null -eq $parent) { break }
                $parent.Dispose()
                $existingDepth++
            }
            $snapshot = [pscustomobject]@{
                Version = 1
                HadDefault = $hasDefault
                Key = $Root.Name + '\' + $path
                ExistingDepth = $existingDepth
                Kind = $kind
                Value = $value
            }
            Assert-OfficeKeySnapshot $snapshot ($Root.Name + '\' + $path) $parts.Count
            # Publish a complete backup before the first registry write. Move does not overwrite.
            $temp = $Backup + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
            try {
                $snapshot | Export-Clixml -LiteralPath $temp
                [IO.File]::Move($temp, $Backup)
            } finally {
                if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
            }
            if ($null -eq $key) { $key = $Root.CreateSubKey($path) }
            $key.SetValue('', 'rundll32', [Microsoft.Win32.RegistryValueKind]::String)
            Write-Output "Disabled. Keep this backup for Restore: $Backup"
            return
        }

        $snapshot = Import-Clixml -LiteralPath $Backup
        Assert-OfficeKeySnapshot $snapshot ($Root.Name + '\' + $path) $parts.Count
        $saved = $snapshot.Value
        if ($snapshot.Kind -eq 'MultiString') { $saved = [string[]]$saved }
        if ($snapshot.Kind -in 'Binary', 'None') { $saved = [byte[]]$saved }
        # Accept a retry after restoration as well as a backup saved before an interrupted write.
        $alreadyRestored = $kind -ceq $snapshot.Kind -and
            ([System.Collections.StructuralComparisons]::StructuralEqualityComparer.Equals($value, $saved))
        if (!$alreadyRestored) {
            if ($kind -cne 'String' -or $value -cne 'rundll32') {
                throw "The default value changed after setup. It was kept. Backup: $Backup"
            }
            if (!$snapshot.HadDefault) {
                $key.DeleteValue('')
            } else {
                $key.SetValue('', $saved, [Microsoft.Win32.RegistryValueKind]$snapshot.Kind)
            }
        }
    } finally {
        if ($null -ne $key) { $key.Dispose() }
    }

    # Only remove newly created, still empty keys, from the leaf upwards.
    for ($depth = $parts.Count; $depth -gt $snapshot.ExistingDepth; $depth--) {
        $prefix = $parts[0..($depth - 1)] -join '\'
        $created = $Root.OpenSubKey($prefix)
        if ($null -eq $created) { continue }
        try { $empty = ($created.SubKeyCount -eq 0 -and $created.ValueCount -eq 0) }
        finally { $created.Dispose() }
        if (!$empty) { break }
        $Root.DeleteSubKey($prefix)
    }
    [IO.File]::Delete($Backup)
    Write-Output 'Restored the previous default value.'
}

if ($MyInvocation.InvocationName -ne '.') {
    if (!$Action) { throw 'Specify -Action Disable or -Action Restore.' }
    $backup = Join-Path $env:LOCALAPPDATA 'HyperCapsLock-OfficeKey-before.clixml'
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $mutex = [Threading.Mutex]::new($false, "Global\HyperCapsLockOfficeKey-$user")
    try {
        try { $acquired = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $acquired = $true }
        if (!$acquired) { throw 'Another Office key operation is running. Try again after it ends.' }
        try { Set-OfficeKeyOverride -Root ([Microsoft.Win32.Registry]::CurrentUser) -Backup $backup -Action $Action }
        finally { $mutex.ReleaseMutex() }
    } finally { $mutex.Dispose() }
}
