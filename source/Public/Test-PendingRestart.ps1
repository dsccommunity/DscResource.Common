<#
    .SYNOPSIS
        Tests if the computer is pending a restart.

    .DESCRIPTION
        Checks the Windows registry and the Configuration Manager client for
        a pending restart. The client check uses DetermineIfRebootPending if
        the CcmExec service exists. Either restart flag indicates a pending restart.

        Use -ErrorAction Stop to distinguish a failed check from a negative result.

    .PARAMETER Check
        Specifies which pending restart checks to perform. Multiple values can be
        specified by using the bitwise OR operator. By default, all checks are performed.

        Available options are:
        - ComponentBasedServicing: Checks Component-Based Servicing registry key
        - WindowsUpdate: Checks Windows Update Auto Update registry key
        - PendingFileRename: Checks the PendingFileRenameOperations value
        - PendingComputerRename: Checks for pending computer rename
        - PendingDomainJoin: Checks for pending domain join
        - ConfigurationManagerClient: Checks Configuration Manager client for pending reboots
        - All: Performs all checks (default)

    .EXAMPLE
        Test-PendingRestart

        Returns $true if the computer is pending a restart, otherwise returns $false.

    .EXAMPLE
        Test-PendingRestart -Check WindowsUpdate, ComponentBasedServicing

        Checks only Windows Update and Component-Based Servicing for pending restarts.
        Returns $true if either condition requires a restart, otherwise returns $false.

    .INPUTS
        None.

    .OUTPUTS
        `System.Boolean`

        Returns true if any selected check indicates a pending restart.
#>
function Test-PendingRestart
{
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('UseSyntacticallyCorrectExamples', '', Justification = 'Because the rule does not yet support parsing the code when a parameter type is not available. The ScriptAnalyzer rule UseSyntacticallyCorrectExamples will always error in the editor due to https://github.com/indented-automation/Indented.ScriptAnalyzerRules/issues/8.')]
    [CmdletBinding()]
    [OutputType([System.Boolean])]
    param
    (
        [Parameter()]
        [PendingRestartCheck]
        $Check = [PendingRestartCheck]::All
    )

    if (-not ($IsWindows -or $PSEdition -eq 'Desktop'))
    {
        $writeErrorParameters = @{
            Message      = $script:localizedData.Test_PendingRestart_UnsupportedOs
            Category     = 'InvalidOperation'
            ErrorId      = 'TPR0001'
            TargetObject = $Check
        }

        Write-Error @writeErrorParameters

        return $false
    }

    $markerPaths = @{
        ComponentBasedServicing = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        WindowsUpdate           = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    }

    $valueParameters = @{
        AllowMissing = $true
        ErrorAction  = 'Stop'
    }

    $markerPresent = $false
    $pendingFileRename = $false
    $pendingComputerRename = $false
    $pendingDomainJoin = $false

    try
    {
        foreach ($marker in $markerPaths.GetEnumerator())
        {
            if ($Check -band [PendingRestartCheck] $marker.Key)
            {
                try
                {
                    $registryKey = Get-Item -LiteralPath $marker.Value -ErrorAction 'Stop'
                }
                catch [System.Management.Automation.ItemNotFoundException]
                {
                    # A missing marker means this check has no pending restart.
                    continue
                }

                $registryKey.Dispose()
                $markerPresent = $true
            }
        }

        if ($Check -band [PendingRestartCheck]::PendingFileRename)
        {
            $sessionManager = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'
            $operations = Get-RegistryPropertyValue @valueParameters -Path $sessionManager -Name 'PendingFileRenameOperations'
            $pendingFileRename = $null -ne $operations
        }

        if ($Check -band [PendingRestartCheck]::PendingComputerRename)
        {
            $computerNamePath = 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName'
            $activeName = Get-RegistryPropertyValue @valueParameters -Path "$computerNamePath\ActiveComputerName" -Name 'ComputerName'
            $pendingName = Get-RegistryPropertyValue @valueParameters -Path "$computerNamePath\ComputerName" -Name 'ComputerName'
            $pendingComputerRename = $null -ne $activeName -and $null -ne $pendingName -and $activeName -ne $pendingName
        }

        if ($Check -band [PendingRestartCheck]::PendingDomainJoin)
        {
            $netlogon = 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon'
            $joinDomain = Get-RegistryPropertyValue @valueParameters -Path $netlogon -Name 'JoinDomain'
            $pendingDomainJoin = $null -ne $joinDomain
        }

        $pendingRestart = $markerPresent -or $pendingFileRename -or $pendingComputerRename -or $pendingDomainJoin

        if (-not ($Check -band [PendingRestartCheck]::ConfigurationManagerClient))
        {
            return $pendingRestart
        }

        # The optional client can be absent. An installed client must report its status.
        $clientService = Get-CimInstance -ClassName 'Win32_Service' -Filter "Name = 'CcmExec'" -ErrorAction 'Stop'

        if (-not $clientService)
        {
            return $pendingRestart
        }

        $clientParameters = @{
            Namespace   = 'root\ccm\ClientSDK'
            ClassName   = 'CCM_ClientUtilities'
            MethodName  = 'DetermineIfRebootPending'
            ErrorAction = 'Stop'
        }

        $status = Invoke-CimMethod @clientParameters
    }
    catch
    {
        $PSCmdlet.WriteError($_)
        return $false
    }

    if ($status.ReturnValue -ne 0 -or $status.RebootPending -isnot [System.Boolean] -or
        $status.IsHardRebootPending -isnot [System.Boolean])
    {
        $message = $script:localizedData.Test_PendingRestart_ClientQueryFailed -f $status.ReturnValue
        $errorParameters = @{
            Exception     = New-Exception -Message $message
            ErrorCategory = 'InvalidResult'
            ErrorId       = 'TPR0002'
            TargetObject  = $clientService
        }

        $errorRecord = New-ErrorRecord @errorParameters
        $PSCmdlet.WriteError($errorRecord)
        return $false
    }

    return $pendingRestart -or $status.RebootPending -or $status.IsHardRebootPending
}
