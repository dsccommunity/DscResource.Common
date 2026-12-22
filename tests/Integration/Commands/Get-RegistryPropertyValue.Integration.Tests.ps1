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

Describe 'Get-RegistryPropertyValue' -Tag 'GetRegistryPropertyValueIntegration' -Skip:($IsLinux -or $IsMacOS) {
    Context 'When the registry key is missing' {
        It 'Should allow a missing key with AllowMissing' {
            $result = @(Get-RegistryPropertyValue -Path 'TestRegistry:\Missing' -Name 'Version' -AllowMissing -ErrorAction 'Stop')

            $result.Count | Should -Be 0
        }

        It 'Should still report a missing key without AllowMissing' {
            { Get-RegistryPropertyValue -Path 'TestRegistry:\Missing' -Name 'Version' -ErrorAction 'Stop' } | Should -Throw
        }
    }

    Context 'When the registry key exists' {
        BeforeAll {
            $path = 'TestRegistry:\Setup'
            $null = New-Item -Path $path -ErrorAction 'Stop'
            $null = New-ItemProperty -Path $path -Name 'Feedback' -PropertyType DWord -Value 0 -ErrorAction 'Stop'
        }

        It 'Should allow a missing name with AllowMissing' {
            $result = @(Get-RegistryPropertyValue -Path $path -Name 'Version' -AllowMissing -ErrorAction 'Stop')

            $result.Count | Should -Be 0
        }

        It 'Should still report a missing name without AllowMissing' {
            { Get-RegistryPropertyValue -Path $path -Name 'Version' -ErrorAction 'Stop' } | Should -Throw
        }

        It 'Should return an existing DWORD value of zero' {
            $result = Get-RegistryPropertyValue -Path $path -Name 'Feedback' -AllowMissing -ErrorAction 'Stop'

            $result | Should -BeOfType ([System.Int32])
            $result | Should -Be 0
        }
    }
}
