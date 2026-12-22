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
    Import-Module -Name $script:moduleName -Force -ErrorAction 'Stop'

    $PSDefaultParameterValues['InModuleScope:ModuleName'] = $script:moduleName
    $PSDefaultParameterValues['Mock:ModuleName'] = $script:moduleName
    $PSDefaultParameterValues['Should:ModuleName'] = $script:moduleName
}

AfterAll {
    $PSDefaultParameterValues.Remove('Mock:ModuleName')
    $PSDefaultParameterValues.Remove('InModuleScope:ModuleName')
    $PSDefaultParameterValues.Remove('Should:ModuleName')

    Remove-Module -Name $script:moduleName
}

Describe 'Get-RegistryPropertyValue' -Tag 'GetRegistryPropertyValue' {
    BeforeAll {
        $mockWrongRegistryPath = 'HKLM:\SOFTWARE\AnyPath'
        $mockPropertyName = 'InstanceName'
        $mockPropertyValue = 'AnyValue'
    }

    It 'Should have the expected parameters' {
        $parameterSets = (Get-Command -Name Get-RegistryPropertyValue).ParameterSets

        $parameterSets.Count | Should -Be 1
        $parameterSets[0].ToString() | Should -Be '[-Path] <string> [-Name] <string> [-AllowMissing] [<CommonParameters>]'
    }

    Context 'When AllowMissing is specified' {
        BeforeAll {
            $mockParameters = @{
                Path         = $mockWrongRegistryPath
                Name         = $mockPropertyName
                AllowMissing = $true
                ErrorAction  = 'Stop'
            }
        }

        Context 'When the key is missing' {
            BeforeAll {
                Mock -CommandName Get-Item -MockWith {
                    throw [System.Management.Automation.ItemNotFoundException]::new('Sökvägen finns inte')
                }
            }

            It 'Should return no value regardless of the message language' {
                $result = @(Get-RegistryPropertyValue @mockParameters)

                $result.Count | Should -Be 0
            }
        }

        Context 'When access to the key fails' {
            BeforeAll {
                Mock -CommandName Get-Item -MockWith {
                    throw [System.UnauthorizedAccessException]::new('Access denied')
                }
            }

            It 'Should propagate the error with ErrorAction Stop' {
                { Get-RegistryPropertyValue @mockParameters } | Should -Throw -ExpectedMessage 'Access denied'
            }

            It 'Should honor an explicit SilentlyContinue and record the error' {
                $parameters = $mockParameters.Clone()
                $parameters.ErrorAction = 'SilentlyContinue'
                $result = Get-RegistryPropertyValue @parameters -ErrorVariable readErrors

                $result | Should -BeNullOrEmpty
                $readErrors[-1].Exception.Message | Should -Be 'Access denied'
            }
        }

        Context 'When the key exists' {
            BeforeAll {
                if (-not ('RegistryValueTestKey' -as [type]))
                {
                    Add-Type -TypeDefinition @'
public class RegistryValueTestKey
{
    public object Value { get; set; }
    public bool Disposed { get; private set; }

    public object GetValue(string name) { return Value; }
    public void Dispose() { Disposed = true; }
}
'@
                }

                Mock -CommandName Get-Item -MockWith {
                    return $mockKey
                }
            }

            BeforeEach {
                $mockKey = [PSCustomObject] @{
                    Disposed = $false
                }

                $mockKey | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
                    $this.Disposed = $true
                }
            }

            It 'Should return no output for a missing name and close the key' {
                $mockKey | Add-Member -MemberType ScriptMethod -Name GetValue -Value {
                    return $null
                }

                $result = @(Get-RegistryPropertyValue @mockParameters)

                $result.Count | Should -Be 0
                $mockKey.Disposed | Should -BeTrue
            }

            It 'Should preserve a DWORD value of zero and close the key' {
                $mockKey | Add-Member -MemberType ScriptMethod -Name GetValue -Value {
                    if ($args[0] -eq 'InstanceName')
                    {
                        return 0
                    }
                }

                $result = Get-RegistryPropertyValue @mockParameters

                $result | Should -BeOfType ([System.Int32])
                $result | Should -Be 0
                $mockKey.Disposed | Should -BeTrue
                Should -Invoke -CommandName Get-Item -Exactly -Times 1 -Scope It -ParameterFilter {
                    $LiteralPath -eq $mockWrongRegistryPath
                }
            }

            BeforeDiscovery {
                $arrayValues = @(
                    @{ Value = [System.Byte[]] @() }
                    @{ Value = [System.Byte[]] @(0) }
                    @{ Value = [System.Byte[]] @(0, 255) }
                    @{ Value = [System.String[]] @() }
                    @{ Value = [System.String[]] @('First') }
                    @{ Value = [System.String[]] @('First', 'Second') }
                )
            }

            It 'Should return one <Value.GetType().Name> with <Value.Length> elements' -ForEach $arrayValues {
                $mockKey = [RegistryValueTestKey]::new()
                $mockKey.Value = $Value

                $result = @(Get-RegistryPropertyValue @mockParameters)

                $result.Count | Should -Be 1
                $result[0].GetType() | Should -Be $Value.GetType()
                $result[0].Length | Should -Be $Value.Length

                for ($index = 0; $index -lt $Value.Length; $index++)
                {
                    $result[0][$index] | Should -Be $Value[$index]
                }

                $mockKey.Disposed | Should -BeTrue
            }

            It 'Should report a read failure and close the key' {
                $mockKey | Add-Member -MemberType ScriptMethod -Name GetValue -Value {
                    throw [System.IO.IOException]::new('Read failed')
                }

                { Get-RegistryPropertyValue @mockParameters } | Should -Throw -ExpectedMessage '*Read failed*'
                $mockKey.Disposed | Should -BeTrue
            }
        }
    }

    Context 'When there are no property in the registry' {
        BeforeAll {
            Mock -CommandName Get-ItemProperty -MockWith {
                return @{
                    'UnknownProperty' = $mockPropertyValue
                }
            }
        }

        It 'Should return $null' {
            $result = Get-RegistryPropertyValue -Path $mockWrongRegistryPath -Name $mockPropertyName

            $result | Should -BeNullOrEmpty

            Should -Invoke -CommandName Get-ItemProperty -Exactly -Times 1 -Scope It
        }
    }

    Context 'When the call to Get-ItemProperty throws an error (i.e. when the path does not exist)' -Skip:($IsLinux -or $IsMacOS) {
        Context 'When not passing ErrorAction parameter' {
            It 'Should not throw an exception and return $null' {
                $result = Get-RegistryPropertyValue -Path $mockWrongRegistryPath -Name $mockPropertyName

                $result | Should -BeNullOrEmpty
            }
        }

        Context 'When passing ErrorAction SilentlyContinue' {
            It 'Should not throw an exception and return $null' {
                $result = Get-RegistryPropertyValue -Path $mockWrongRegistryPath -Name $mockPropertyName -ErrorAction 'SilentlyContinue'

                $result | Should -BeNullOrEmpty
            }
        }

        Context 'When passing ErrorAction Ignore' {
            It 'Should not throw an exception and return $null' {
                $result = Get-RegistryPropertyValue -Path $mockWrongRegistryPath -Name $mockPropertyName -ErrorAction 'Ignore'

                $result | Should -BeNullOrEmpty
            }
        }

        Context 'When passing ErrorAction Continue' {
            BeforeAll {
                # TODO: This might work in Pester 6 using `Should-Throw -AllowNonTerminatingError`.
                Write-Verbose -Message 'Get-ItemProperty is intentionally throwing an non-terminating error, because there was not a known way to mock it.' -Verbose
            }

            It 'Should throw a non-terminating error and return $null' {
                $result = Get-RegistryPropertyValue -Path $mockWrongRegistryPath -Name $mockPropertyName -ErrorAction 'Continue'

                $result | Should -BeNullOrEmpty
            }
        }

        Context 'When passing ErrorAction Stop' {
            It 'Should throw a terminating error' {
                { Get-RegistryPropertyValue -Path $mockWrongRegistryPath -Name $mockPropertyName -ErrorAction 'Stop' } | Should -Throw
            }
        }
    }

    Context 'When there are a property in the registry' {
        BeforeAll {
            $mockCorrectRegistryPath = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\RS'

            Mock -CommandName Get-ItemProperty -MockWith {
                return @{
                    $mockPropertyName = $mockPropertyValue
                }
            }
        }

        It 'Should return the correct value' {
            $result = Get-RegistryPropertyValue -Path $mockCorrectRegistryPath -Name $mockPropertyName

            $result | Should -Be $mockPropertyValue

            Should -Invoke -CommandName Get-ItemProperty -Exactly -Times 1 -Scope It
        }
    }
}
