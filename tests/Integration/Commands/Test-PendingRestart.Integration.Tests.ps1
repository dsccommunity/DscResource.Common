[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Suppressing this rule because Script Analyzer does not understand Pester syntax.')]
param ()

BeforeAll {
    Import-Module -Name 'DscResource.Common' -Force -ErrorAction 'Stop'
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

    Context 'When checking the <Check> marker' -ForEach $markers {
        It 'Should match the read-only registry lookup' {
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

    Context 'When checking the optional Configuration Manager client' {
        It 'Should match the restart status reported by the client or return false if it is absent' {
            $service = Get-Service -Name 'CcmExec*' -ErrorAction 'Stop' |
                Where-Object -FilterScript { $_.Name -eq 'CcmExec' }

            $expected = $false

            if ($service)
            {
                $parameters = @{
                    Namespace   = 'root\ccm\ClientSDK'
                    ClassName   = 'CCM_ClientUtilities'
                    MethodName  = 'DetermineIfRebootPending'
                    ErrorAction = 'Stop'
                }

                $status = Invoke-CimMethod @parameters
                $status.ReturnValue | Should -Be 0
                $expected = $status.RebootPending -or $status.IsHardRebootPending
            }

            $result = Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop'

            Should -ActualValue $result -BeOfType ([System.Boolean])
            $result | Should -Be $expected
        }
    }
}
