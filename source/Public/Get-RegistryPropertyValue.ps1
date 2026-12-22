<#
    .SYNOPSIS
        Returns the value of the property specified in the Name parameter.

    .DESCRIPTION
        Returns the value of the property specified in the Name parameter at the
        location provided in the Path parameter.

    .PARAMETER Path
        Specifies the path where to look for the specified property name.

    .PARAMETER Name
        Specifies the name of the property to return the value for.

    .PARAMETER AllowMissing
        Treats Path and Name as literal names. Returns no value if the registry
        key or named value does not exist. Other errors follow the caller's
        error action preference.

    .INPUTS
        None.

    .OUTPUTS
        `System.Object`

        Returns the registry value in its stored type.

    .EXAMPLE
        Get-RegistryPropertyValue -Path 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\RS' -Name 'RS'

        Returns the value of the property RS at the specified path.

    .EXAMPLE
        Get-RegistryPropertyValue -Path 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\RS' -Name 'RS' -ErrorAction 'Stop'

        Returns the value of the property RS at the specified path, and throws an
        exception if either that path or the name does not exist.

    .EXAMPLE
        Get-RegistryPropertyValue -Path 'HKCU:\SOFTWARE\Microsoft\Wisp\Touch' -Name 'Friction' -ErrorAction 'SilentlyContinue'

        Returns the value of the property Friction at the specified path, and
        suppresses any errors that may occur if the path or the name does not exist.

    .EXAMPLE
        Get-RegistryPropertyValue -Path 'HKCU:\Software\Example' -Name 'Version' -AllowMissing -ErrorAction 'Stop'

        Returns the version if it exists. A missing key or value is allowed,
        but an access failure stops the command.

    .NOTES
        Without AllowMissing or an explicit ErrorAction, the command suppresses
        non-terminating errors from Get-ItemProperty.
#>
function Get-RegistryPropertyValue
{
    [CmdletBinding()]
    [OutputType([System.Object])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Path,

        [Parameter(Mandatory = $true)]
        [System.String]
        $Name,

        [Parameter()]
        [System.Management.Automation.SwitchParameter]
        $AllowMissing
    )

    if ($AllowMissing.IsPresent)
    {
        try
        {
            $registryKey = Get-Item -LiteralPath $Path -ErrorAction 'Stop'
        }
        catch [System.Management.Automation.ItemNotFoundException]
        {
            # The caller permits a missing key.
            return
        }
        catch
        {
            $PSCmdlet.WriteError($_)
            return
        }

        try
        {
            # GetValue returns null for a missing name without a provider error.
            $value = $registryKey.GetValue($Name)

            if ($null -ne $value)
            {
                # Keep binary and multi-string values as a single registry value.
                $PSCmdlet.WriteObject($value, $false)
            }
        }
        catch
        {
            $PSCmdlet.WriteError($_)
        }
        finally
        {
            $registryKey.Dispose()
        }

        return
    }

    $getRegistryPropertyValueResult = $null

    if (-not $PSBoundParameters.ContainsKey('ErrorAction'))
    {
        $ErrorActionPreference = 'SilentlyContinue'
    }

    $getItemPropertyResult = Get-ItemProperty -Path $Path -Name $Name -ErrorAction:$ErrorActionPreference

    if ($null -ne $getItemPropertyResult)
    {
        # If the property name is not found, Get-ItemProperty will return $null.
        $getRegistryPropertyValueResult = $getItemPropertyResult.$Name
    }

    return $getRegistryPropertyValueResult
}
