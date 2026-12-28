[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Suppressing this rule because Script Analyzer does not understand Pester syntax.')]
param ()

BeforeDiscovery {
    try
    {
        if (-not (Get-Module -Name 'DscResource.Test'))
        {
            # Assumes dependencies have been resolved, so if this module is not available, run 'noop' task.
            if (-not (Get-Module -Name 'DscResource.Test' -ListAvailable))
            {
                # Redirect all streams to $null, except the error stream (stream 2)
                & "$PSScriptRoot/../../../build.ps1" -Tasks 'noop' 3>&1 4>&1 5>&1 6>&1 > $null
            }

            # If the dependencies have not been resolved, this will throw an error.
            Import-Module -Name 'DscResource.Test' -Force -ErrorAction 'Stop'
        }
    }
    catch [System.IO.FileNotFoundException]
    {
        throw 'DscResource.Test module dependency not found. Please run ".\build.ps1 -ResolveDependency -Tasks build" first.'
    }
}

BeforeAll {
    $script:moduleName = 'DscResource.Common'

    Import-Module -Name $script:moduleName -Force -ErrorAction 'Stop'
}

Describe 'Test-PendingRestart' -Tag 'TestPendingRestartIntegration' -Skip:($IsLinux -or $IsMacOS) {
    BeforeDiscovery {
        $markers = @(
            @{
                Check  = 'ComponentBasedServicing'
                SubKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
            }
            @{
                Check  = 'WindowsUpdate'
                SubKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
            }
        )
    }

    It 'Should match the read-only registry lookup for <Check>' -ForEach $markers {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($SubKey, $false)
        $expected = $null -ne $key

        if ($expected)
        {
            $key.Dispose()
        }

        $result = Test-PendingRestart -Check $Check -ErrorAction 'Stop'

        Should -ActualValue $result -BeOfType ([System.Boolean])
        $result | Should -Be $expected
    }
}
