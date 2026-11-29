# Only exercise fresh, per-test HKCU keys; never pass the user's real HKCU root to the helper.
. (Join-Path $PSScriptRoot '../windows/office-key/OfficeKey.ps1')
function Assert-True($condition, $message) { if (!$condition) { throw $message } }
function Assert-Refused([scriptblock]$operation) {
    try { & $operation } catch { return }
    throw 'Expected the operation to refuse.'
}

$registry = [Microsoft.Win32.Registry]::CurrentUser
$fixture = 'Software\HyperCapsLock-Tests-' + [guid]::NewGuid().ToString('N')
$root = $registry.CreateSubKey($fixture)
$backup = Join-Path ([IO.Path]::GetTempPath()) ('HyperCapsLock-' + [guid]::NewGuid().ToString('N') + '.clixml')
$path = 'Software\Classes\ms-officeapp\Shell\Open\Command'
function Change($action) { Set-OfficeKeyOverride -Root $root -Backup $backup -Action $action }
try {
    Change Disable
    Assert-Refused { Change Disable }
    Change Restore
    Assert-True ($root.SubKeyCount -eq 0) 'Originally absent path should be absent after restore.'

    $key = $root.CreateSubKey($path)
    try {
        $key.SetValue('other', 'before')
        $key.CreateSubKey('other-child').Dispose()
        Change Disable
        $key.SetValue('other', 'after')
        Change Restore
        Assert-True ($key.GetValueNames() -notcontains '') 'Originally missing default should be removed.'
        Assert-True ($key.GetValue('other') -eq 'after' -and $key.SubKeyCount -eq 1) 'Other data must survive.'

        $cases = @(
            @{ Kind = 'String'; Value = '' },
            @{ Kind = 'ExpandString'; Value = '%TEMP%\My App.exe' },
            @{ Kind = 'Binary'; Value = [byte[]](0, 63, 255) },
            @{ Kind = 'MultiString'; Value = [string[]]('two', 'values') },
            @{ Kind = 'DWord'; Value = [int]42 },
            @{ Kind = 'QWord'; Value = [long]4294967296 }
        )
        foreach ($case in $cases) {
            $key.SetValue('', $case.Value, [Microsoft.Win32.RegistryValueKind]$case.Kind)
            Change Disable
            Assert-True ($key.GetValue('') -ceq 'rundll32') 'Expected override.'
            Change Restore
            $restored = $key.GetValue('', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            Assert-True ($key.GetValueKind('').ToString() -eq $case.Kind) 'Expected original type.'
            Assert-True ([System.Collections.StructuralComparisons]::StructuralEqualityComparer.Equals($restored, $case.Value)) 'Expected original data.'
        }

        Change Disable
        $original = [IO.File]::ReadAllBytes($backup)
        $corruptions = @(
            { param($s) $s.PSObject.Properties.Remove('Kind') },
            { param($s) $s.PSObject.Properties.Remove('Value') },
            { param($s) $s.PSObject.Properties.Remove('Key') },
            { param($s) $s.PSObject.Properties.Remove('ExistingDepth') },
            { param($s) $s.PSObject.Properties.Remove('HadDefault') },
            { param($s) $s.PSObject.Properties.Remove('Version') },
            { param($s) $s.HadDefault = $false },
            { param($s) $s.Kind = $null },
            { param($s) $s.Kind = 'Binary' },
            { param($s) $s.ExistingDepth = '6' },
            { param($s) $s.ExistingDepth = 2 },
            { param($s) $s.Value = 'not a QWord' }
        )
        foreach ($corrupt in $corruptions) {
            [IO.File]::WriteAllBytes($backup, $original)
            $snapshot = Import-Clixml -LiteralPath $backup
            & $corrupt $snapshot
            $snapshot | Export-Clixml -LiteralPath $backup
            $before = [IO.File]::ReadAllBytes($backup)
            Assert-Refused { Change Restore }
            Assert-True ($key.GetValue('') -ceq 'rundll32') 'Malformed metadata must not alter the registry.'
            Assert-True ([System.Collections.StructuralComparisons]::StructuralEqualityComparer.Equals($before, [IO.File]::ReadAllBytes($backup))) 'Malformed backup must be kept.'
        }
        [IO.File]::WriteAllBytes($backup, $original)
        $key.SetValue('', 'changed in another app')
        Assert-Refused { Change Restore }
        Assert-True ($key.GetValue('') -ceq 'changed in another app' -and (Test-Path -LiteralPath $backup)) 'Expected conflict preservation.'
    } finally { $key.Dispose() }
} finally {
    $root.Dispose()
    $registry.DeleteSubKeyTree($fixture)
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup }
}
