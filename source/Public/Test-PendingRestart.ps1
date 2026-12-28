<#
    .SYNOPSIS
        Tests if the computer is pending a restart.

    .DESCRIPTION
        Checks the Windows registry and the Configuration Manager client for
        a pending restart. The client check uses DetermineIfRebootPending if
        the CcmExec service exists. Either restart flag indicates a pending restart.

        Use -ErrorAction Stop to distinguish a failed check from a negative result.
        If you continue after an error, the result includes all successful checks.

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

    $pendingRestart = $false
    $markerPaths = [ordered] @{
        ComponentBasedServicing = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        WindowsUpdate           = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    }

    foreach ($marker in $markerPaths.GetEnumerator())
    {
        if (-not ($Check -band [PendingRestartCheck] $marker.Key))
        {
            continue
        }

        try
        {
            $registryKey = Get-Item -LiteralPath $marker.Value -ErrorAction 'Stop'
            $registryKey.Dispose()
        }
        catch [System.Management.Automation.ItemNotFoundException]
        {
            # A missing marker means this check has no pending restart.
            continue
        }
        catch
        {
            $PSCmdlet.WriteError($_)
            continue
        }

        $pendingRestart = $true
    }

    $valueChecks = [ordered] @{
        PendingFileRename = @{
            Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'
            Name = 'PendingFileRenameOperations'
        }
        PendingDomainJoin = @{
            Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon'
            Name = 'JoinDomain'
        }
    }

    foreach ($valueCheck in $valueChecks.GetEnumerator())
    {
        if (-not ($Check -band [PendingRestartCheck] $valueCheck.Key))
        {
            continue
        }

        $valueParameters = $valueCheck.Value

        try
        {
            $value = Get-RegistryPropertyValue @valueParameters -AllowMissing -ErrorAction 'Stop'
        }
        catch
        {
            $PSCmdlet.WriteError($_)
            continue
        }

        # AllowMissing preserves empty registry arrays. They contain no pending operation.
        if ($null -ne $value -and @($value).Count -gt 0)
        {
            $pendingRestart = $true
        }
    }

    if ($Check -band [PendingRestartCheck]::PendingComputerRename)
    {
        $computerNamePath = 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName'
        $nameParameters = @{
            Name         = 'ComputerName'
            AllowMissing = $true
            ErrorAction  = 'Stop'
        }

        try
        {
            $activeName = Get-RegistryPropertyValue @nameParameters -Path "$computerNamePath\ActiveComputerName"
            $pendingName = Get-RegistryPropertyValue @nameParameters -Path "$computerNamePath\ComputerName"
        }
        catch
        {
            $PSCmdlet.WriteError($_)
            $pendingName = $null
        }

        if ($null -ne $pendingName -and $null -ne $activeName -and $activeName -ne $pendingName)
        {
            $pendingRestart = $true
        }
    }

    if (-not ($Check -band [PendingRestartCheck]::ConfigurationManagerClient))
    {
        return $pendingRestart
    }

    # The optional client can be absent. An installed client must report its status.
    try
    {
        $clientService = Get-CimInstance -ClassName 'Win32_Service' -Filter "Name = 'CcmExec'" -ErrorAction 'Stop'
    }
    catch
    {
        $PSCmdlet.WriteError($_)
        return $pendingRestart
    }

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

    try
    {
        $status = Invoke-CimMethod @clientParameters
    }
    catch
    {
        $PSCmdlet.WriteError($_)
        return $pendingRestart
    }

    if ($status.ReturnValue -ne 0 -or $status.RebootPending -isnot [System.Boolean] -or
        $status.IsHardRebootPending -isnot [System.Boolean])
    {
        $message = $script:localizedData.Test_PendingRestart_ClientQueryFailed -f $status.ReturnValue
        $errorParameters = @{
            Exception     = New-Exception -Message $message
            ErrorCategory = 'InvalidResult'
            ErrorId       = 'TPR0002'
            TargetObject  = $status
        }

        $errorRecord = New-ErrorRecord @errorParameters
        $PSCmdlet.WriteError($errorRecord)
        return $pendingRestart
    }

    return $pendingRestart -or $status.RebootPending -or $status.IsHardRebootPending
}
