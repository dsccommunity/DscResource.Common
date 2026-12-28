[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param ()

BeforeDiscovery {
    try
    {
        if (-not (Get-Module -Name 'DscResource.Test'))
        {
            # Assumes dependencies has been resolved, so if this module is not available, run 'noop' task.
            if (-not (Get-Module -Name 'DscResource.Test' -ListAvailable))
            {
                # Redirect all streams to $null, except the error stream (stream 2)
                & "$PSScriptRoot/../../../build.ps1" -Tasks 'noop' 3>&1 4>&1 5>&1 6>&1 > $null
            }

            # If the dependencies has not been resolved, this will throw an error.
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

    # Make sure there are not other modules imported that will conflict with mocks.
    Get-Module -Name $script:moduleName -All | Remove-Module -Force

    # Re-import the module using force to get any code changes between runs.
    $script:mockModule = Import-Module -Name $script:moduleName -Force -PassThru -ErrorAction 'Stop'

    $PSDefaultParameterValues['Mock:ModuleName'] = $script:moduleName
    $PSDefaultParameterValues['Should:ModuleName'] = $script:moduleName
}

AfterAll {
    $PSDefaultParameterValues.Remove('Mock:ModuleName')
    $PSDefaultParameterValues.Remove('Should:ModuleName')

    Remove-Module -Name $script:moduleName
}

Describe 'Test-PendingRestart' {
    It 'Should have a single parameter set with an optional Check parameter' {
        $mockSets = (Get-Command -Name Test-PendingRestart).ParameterSets

        $mockSets.Count | Should -Be 1
        $mockSets[0].Name | Should -Be '__AllParameterSets'
        $mockSets[0].ToString() | Should -Be '[[-Check] <PendingRestartCheck>] [<CommonParameters>]'
        $mockSets[0].Parameters.Where({ $_.ValueFromPipeline }) | Should -BeNullOrEmpty
    }

    Context 'When running on a non-Windows system' -Skip:($IsWindows -or $PSEdition -eq 'Desktop') {
        BeforeAll {
            Mock -CommandName Write-Error
        }

        It 'Should write an error and return $false' {
            Test-PendingRestart | Should -BeFalse

            Should -Invoke -CommandName Write-Error -Exactly -Times 1 -Scope It
        }
    }

    Context 'When running on Windows' {
        BeforeAll {
            if ($IsLinux -or $IsMacOS)
            {
                # Keep the platform flag and CIM stubs local to this test's module instance.
                & $script:mockModule {
                    New-Variable -Name IsWindows -Scope Script -Value $true -Force

                    # Supply the Windows cmdlet signatures for Pester on other platforms.
                    function script:Get-CimInstance
                    {
                        [CmdletBinding()]
                        [OutputType([System.Object])]
                        param
                        (
                            [Parameter()]
                            [System.String]
                            $ClassName,

                            [Parameter()]
                            [System.String]
                            $Filter
                        )
                    }

                    function script:Invoke-CimMethod
                    {
                        [CmdletBinding()]
                        [OutputType([System.Object])]
                        param
                        (
                            [Parameter()]
                            [System.String]
                            $Namespace,

                            [Parameter()]
                            [System.String]
                            $ClassName,

                            [Parameter()]
                            [System.String]
                            $MethodName
                        )
                    }
                }
            }

            Mock -CommandName Get-CimInstance
            Mock -CommandName Invoke-CimMethod

            Mock -CommandName Get-Item -MockWith {
                $mockKeyPath = [System.String] $LiteralPath

                if (-not $mockRegistry.ContainsKey($mockKeyPath))
                {
                    throw [System.Management.Automation.ItemNotFoundException]::new()
                }

                $mockKey = [PSCustomObject] @{
                    Values = $mockRegistry[$mockKeyPath]
                }

                $mockKey | Add-Member -MemberType ScriptMethod -Name GetValue -Value {
                    # Keep registry arrays intact, including an empty multi-string.
                    $mockValue = $this.Values[$args[0]]

                    if ($mockValue -is [System.Array])
                    {
                        Write-Output -NoEnumerate -InputObject $mockValue
                    }
                    else
                    {
                        return $mockValue
                    }
                }

                $mockKey | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}

                return $mockKey
            }
        }

        BeforeEach {
            $mockRegistry = @{}
        }

        BeforeDiscovery {
            $mockMarkers = @(
                @{
                    MockCheck = 'ComponentBasedServicing'
                    MockPath  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
                }
                @{
                    MockCheck = 'WindowsUpdate'
                    MockPath  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
                }
            )
        }

        Context 'When checking <MockCheck>' -ForEach $mockMarkers {
            Context 'When the marker key is empty' {
                BeforeEach {
                    $mockRegistry[$mockPath] = @{}
                }

                It 'Should detect an empty key' {
                    Test-PendingRestart -Check $mockCheck -ErrorAction 'Stop' | Should -BeTrue
                }

                It 'Should detect the marker by default and with All' {
                    Test-PendingRestart -ErrorAction 'Stop' | Should -BeTrue
                    Test-PendingRestart -Check All -ErrorAction 'Stop' | Should -BeTrue
                }

                It 'Should detect the marker in a combination' {
                    Test-PendingRestart -Check WindowsUpdate, ComponentBasedServicing -ErrorAction 'Stop' | Should -BeTrue
                    Should -Invoke -CommandName Get-CimInstance -Times 0 -Exactly -Scope It
                }
            }

            Context 'When the marker key has a named value' {
                It 'Should detect a key with a named value' {
                    $mockRegistry[$mockPath] = @{ Marker = 1 }

                    Test-PendingRestart -Check $mockCheck -ErrorAction 'Stop' | Should -BeTrue
                }
            }

            Context 'When the marker key is missing' {
                It 'Should return false for a missing key' {
                    $mockResult = Test-PendingRestart -Check $mockCheck -ErrorAction 'Stop'

                    Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                    $mockResult | Should -BeFalse
                }
            }

            Context 'When access to the marker fails' {
                BeforeAll {
                    Mock -CommandName Get-Item -MockWith {
                        throw [System.UnauthorizedAccessException]::new('Access denied')
                    }
                }

                It 'Should report a registry access failure' {
                    $null = { Test-PendingRestart -Check $mockCheck -ErrorAction 'Stop' } |
                        Should -Throw -ExpectedMessage 'Access denied'
                }
            }
        }

        Context 'When only an unselected check would report a restart' {
            It 'Should read only the selected keys and return one Boolean false' {
                $mockRegistry['HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'] = @{}

                $mockResult = Test-PendingRestart -Check ComponentBasedServicing, PendingDomainJoin -ErrorAction 'Stop'

                Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                $mockResult | Should -BeFalse
                Should -Invoke -CommandName Get-Item -Exactly -Times 2 -Scope It
                Should -Invoke -CommandName Get-Item -Exactly -Times 0 -Scope It -ParameterFilter {
                    $LiteralPath -like '*\RebootRequired'
                }
                Should -Invoke -CommandName Get-CimInstance -Exactly -Times 0 -Scope It
            }
        }

        Context 'When the client and all registry indicators are absent' {
            It 'Should return one Boolean false without querying the client' {
                $mockResult = Test-PendingRestart -ErrorAction 'Stop'

                Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                $mockResult | Should -BeFalse
                Should -Invoke -CommandName Invoke-CimMethod -Exactly -Times 0 -Scope It
            }

            It 'Should return false for the client check alone' {
                $mockResult = Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop'

                Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                $mockResult | Should -BeFalse
            }
        }

        Context 'When a named registry value cannot be read' {
            BeforeAll {
                Mock -CommandName Get-Item -MockWith {
                    throw [System.UnauthorizedAccessException]::new('Access denied')
                }
            }

            BeforeDiscovery {
                $mockNamedChecks = @('PendingFileRename', 'PendingComputerRename', 'PendingDomainJoin')
            }

            It 'Should report the failure for <_>' -ForEach $mockNamedChecks {
                $mockCheck = $_
                $null = { Test-PendingRestart -Check $mockCheck -ErrorAction 'Stop' } |
                    Should -Throw -ExpectedMessage 'Access denied'
            }
        }

        Context 'When the file rename list is empty' {
            It 'Should return false' {
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'] = @{
                    PendingFileRenameOperations = [System.String[]] @()
                }

                $mockResult = Test-PendingRestart -Check PendingFileRename -ErrorAction 'Stop'

                Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                $mockResult | Should -BeFalse
            }
        }

        Context 'When file rename operations are pending' {
            It 'Should detect the named value' {
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'] = @{
                    PendingFileRenameOperations = @('file1', 'file2')
                }

                Test-PendingRestart -Check PendingFileRename -ErrorAction 'Stop' | Should -BeTrue
                Test-PendingRestart -ErrorAction 'Stop' | Should -BeTrue
            }
        }

        Context 'When the computer name changes' {
            It 'Should compare the active and configured names' {
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName'] = @{
                    ComputerName = 'Computer1'
                }
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName'] = @{
                    ComputerName = 'Computer2'
                }

                Test-PendingRestart -Check PendingComputerRename -ErrorAction 'Stop' | Should -BeTrue
                Test-PendingRestart -ErrorAction 'Stop' | Should -BeTrue
            }
        }

        Context 'When the active and configured names match' {
            It 'Should return false' {
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName'] = @{
                    ComputerName = 'Computer1'
                }
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName'] = @{
                    ComputerName = 'Computer1'
                }

                $mockResult = Test-PendingRestart -Check PendingComputerRename -ErrorAction 'Stop'

                Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                $mockResult | Should -BeFalse
            }
        }

        Context 'When only the active computer name is present' {
            It 'Should return false' {
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName'] = @{
                    ComputerName = 'Computer1'
                }

                $mockResult = Test-PendingRestart -Check PendingComputerRename -ErrorAction 'Stop'

                Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                $mockResult | Should -BeFalse
            }
        }

        Context 'When the domain join value is an empty array' {
            It 'Should return false' {
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon'] = @{ JoinDomain = [System.Byte[]] @() }

                $mockResult = Test-PendingRestart -Check PendingDomainJoin -ErrorAction 'Stop'

                Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                $mockResult | Should -BeFalse
            }
        }

        Context 'When a domain join is pending' {
            It 'Should detect the JoinDomain value' {
                $mockRegistry['HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon'] = @{ JoinDomain = 1 }

                Test-PendingRestart -Check PendingDomainJoin -ErrorAction 'Stop' | Should -BeTrue
                Test-PendingRestart -ErrorAction 'Stop' | Should -BeTrue
            }
        }

        Context 'When the service lookup fails' {
            BeforeAll {
                Mock -CommandName Get-CimInstance -MockWith {
                    throw [System.UnauthorizedAccessException]::new('Service access denied')
                }
            }

            It 'Should report an error and return one Boolean false with Continue' {
                $mockResult = @(Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Continue' 2>&1)

                $mockResult.Count | Should -Be 2
                $mockResult[0] | Should -BeOfType ([System.Management.Automation.ErrorRecord])
                $mockResult[0].Exception.Message | Should -Be 'Service access denied'
                $mockResult[1] | Should -BeOfType ([System.Boolean])
                $mockResult[1] | Should -BeFalse
            }

            It 'Should keep a confirmed restart if the caller continues after the error' {
                $mockRegistry['HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'] = @{}

                $mockResult = @(Test-PendingRestart -ErrorAction 'Continue' 2>&1)

                $mockResult.Count | Should -Be 2
                $mockResult[0].Exception.Message | Should -Be 'Service access denied'
                $mockResult[1] | Should -BeTrue
            }

            It 'Should report the failure and skip the client query' {
                $null = { Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop' } |
                    Should -Throw -ExpectedMessage 'Service access denied'
                Should -Invoke -CommandName Invoke-CimMethod -Exactly -Times 0 -Scope It
            }
        }

        Context 'When the Configuration Manager client is installed' {
            BeforeAll {
                Mock -CommandName Get-CimInstance -ParameterFilter {
                    $ClassName -eq 'Win32_Service' -and $Filter -eq "Name = 'CcmExec'"
                } -MockWith {
                    return [PSCustomObject] @{ Name = 'CcmExec' }
                }

                Mock -CommandName Invoke-CimMethod -ParameterFilter {
                    $Namespace -eq 'root\ccm\ClientSDK' -and $ClassName -eq 'CCM_ClientUtilities' -and
                        $MethodName -eq 'DetermineIfRebootPending'
                } -MockWith {
                    return $mockStatus
                }
            }

            Context 'When the status query fails' {
                BeforeAll {
                    Mock -CommandName Invoke-CimMethod -ParameterFilter { $MethodName -eq 'DetermineIfRebootPending' } -MockWith {
                        throw [System.UnauthorizedAccessException]::new('Client access denied')
                    }
                }

                It 'Should report a client access failure' {
                    $null = { Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop' } |
                        Should -Throw -ExpectedMessage 'Client access denied'
                }
            }

            Context 'When neither restart flag is set' {
                It 'Should return false' {
                    $mockStatus = [PSCustomObject] @{
                        ReturnValue         = 0
                        RebootPending       = $false
                        IsHardRebootPending = $false
                    }

                    $mockResult = Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop'

                    Should -ActualValue $mockResult -BeOfType ([System.Boolean])
                    $mockResult | Should -BeFalse
                }
            }

            BeforeDiscovery {
                $mockFlags = @(
                    @{ MockFlag = 'RebootPending' }
                    @{ MockFlag = 'IsHardRebootPending' }
                )
            }

            Context 'When <MockFlag> is set' -ForEach $mockFlags {
                It 'Should detect the restart on its own, by default and with All' {
                    $mockStatus = [PSCustomObject] @{
                        ReturnValue         = 0
                        RebootPending       = $mockFlag -eq 'RebootPending'
                        IsHardRebootPending = $mockFlag -eq 'IsHardRebootPending'
                    }

                    Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop' | Should -BeTrue
                    Test-PendingRestart -ErrorAction 'Stop' | Should -BeTrue
                    Test-PendingRestart -Check All -ErrorAction 'Stop' | Should -BeTrue
                }
            }

            Context 'When a Windows marker exists and the client query returns an error code' {
                It 'Should keep the confirmed restart and report the client error' {
                    $mockRegistry['HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'] = @{}
                    $mockStatus = [PSCustomObject] @{ ReturnValue = 5 }

                    $mockResult = @(Test-PendingRestart -Check All -ErrorAction 'Continue' 2>&1)

                    $mockResult.Count | Should -Be 2
                    $mockResult[0].FullyQualifiedErrorId | Should -Be 'TPR0002,Test-PendingRestart'
                    $mockResult[1] | Should -BeTrue
                }
            }

            Context 'When the client returns an error code with a restart flag' {
                It 'Should report the failed query' {
                    $mockStatus = [PSCustomObject] @{
                        ReturnValue         = 5
                        RebootPending       = $true
                        IsHardRebootPending = $false
                    }

                    $null = { Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop' } |
                        Should -Throw -ErrorId 'TPR0002,Test-PendingRestart'
                }
            }

            Context 'When the client returns no response' {
                It 'Should report an error and return one Boolean false with Continue' {
                    $mockStatus = $null

                    $mockResult = @(Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Continue' 2>&1)

                    $mockResult.Count | Should -Be 2
                    $mockResult[0] | Should -BeOfType ([System.Management.Automation.ErrorRecord])
                    $mockResult[0].FullyQualifiedErrorId | Should -Be 'TPR0002,Test-PendingRestart'
                    $mockResult[1] | Should -BeOfType ([System.Boolean])
                    $mockResult[1] | Should -BeFalse
                }
            }

            Context 'When the client returns an incomplete status' {
                It 'Should report an incomplete status' {
                    $mockStatus = [PSCustomObject] @{ ReturnValue = 0 }

                    $null = { Test-PendingRestart -Check ConfigurationManagerClient -ErrorAction 'Stop' } |
                        Should -Throw -ErrorId 'TPR0002,Test-PendingRestart'
                }
            }
        }
    }
}
