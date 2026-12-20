<#
.SYNOPSIS
    Start the built-in Windows Picture Password enrollment wizard on Windows 11
    builds where Settings hides the entry for accounts that never enrolled.

.DESCRIPTION
    Verified on Windows 11 26H2 build 26300.10251, local account, PowerShell 5.1.
    The script only calls the native enrollment COM object; it does not modify
    system files or registry values itself.

    If started from an elevated process it relaunches itself through Explorer so
    that the wizard runs with a normal (non-elevated) token. An elevated wizard
    cannot open the file picker: it reports "Registration failed" right after
    "Choose picture".

.PARAMETER CheckOnly
    Self-test only: verify the non-elevated relaunch works; do not open the wizard.

.PARAMETER NoRelaunch
    Internal: set on the relaunched child so it never relaunches again.
#>
param([switch]$CheckOnly, [switch]$NoRelaunch)

$ErrorActionPreference = 'Stop'
$scriptPath = $PSCommandPath
$logPath = Join-Path $PSScriptRoot 'wizard.log'

function Write-Log([string]$msg) {
    try { Add-Content -LiteralPath $logPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8 } catch { }
}

function Test-Administrator {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$elevated = Test-Administrator
Write-Log ("started: user={0} admin={1} checkOnly={2}" -f $id.Name, $elevated, [bool]$CheckOnly)

if ($elevated -and -not $NoRelaunch) {
    # An elevated wizard cannot open the file picker ("Registration failed" right
    # after clicking "Choose picture"). Explorer launches shortcuts with the
    # logged-on user's normal token, so use a temporary .lnk to relaunch ourselves.
    Write-Log 'elevated: relaunching this script through Explorer with a normal token...'
    try {
        $lnk = Join-Path $env:TEMP ('picture-password-' + [guid]::NewGuid().ToString('N') + '.lnk')
        $argLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -File "' + $scriptPath + '" -NoRelaunch'
        if ($CheckOnly) { $argLine += ' -CheckOnly' }
        $ws = New-Object -ComObject WScript.Shell
        $s = $ws.CreateShortcut($lnk)
        $s.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $s.Arguments = $argLine
        $s.WorkingDirectory = $PSScriptRoot
        $s.Save()
        Start-Process explorer.exe -ArgumentList ('"' + $lnk + '"')
        Write-Log 'relaunch requested; this elevated instance exits'
        exit 0
    } catch {
        Write-Log ('ERROR: could not relaunch non-elevated: ' + $_.Exception.Message)
        exit 1
    }
}

if ($elevated) {
    Write-Log 'ERROR: still elevated after relaunch. Refusing to open the wizard (file picker would fail).'
    exit 1
}

try {
    $build = [Environment]::OSVersion.Version.Build
    Write-Log ("windows build={0}" -f $build)

    if ($CheckOnly) {
        Write-Log 'checkOnly: non-elevated launch OK (wizard not opened)'
        exit 0
    }

    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.Application]::EnableVisualStyles()

    # A real visible top-level owner window is required: a NULL owner leaves the
    # wizard's controls disabled.
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Picture Password Wizard Host (can be minimized)'
    $form.Width = 420; $form.Height = 180
    $form.StartPosition = 'CenterScreen'
    $form.ShowInTaskbar = $true
    $form.Show()
    [System.Windows.Forms.Application]::DoEvents()

    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class PicPwdWizardEntry {
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  public delegate int Fn(IntPtr self, IntPtr owner, int mode);
  public static int Run(IntPtr owner, int mode) {
    var t = Type.GetTypeFromCLSID(new Guid("0fafd998-c8e8-42a1-86d7-7c10c664a415"));
    object o = Activator.CreateInstance(t);
    IntPtr unk = Marshal.GetIUnknownForObject(o);
    Guid g = new Guid("7fb17b98-97a2-42ad-911a-7eeec25ff600");
    IntPtr p;
    int hr = Marshal.QueryInterface(unk, ref g, out p);
    if (hr != 0) return hr;
    IntPtr vtbl = Marshal.ReadIntPtr(p);
    IntPtr fn = Marshal.ReadIntPtr(vtbl, 3 * 8);
    var del = (Fn)Marshal.GetDelegateForFunctionPointer(fn, typeof(Fn));
    return del(p, owner, mode);
  }
}
"@

    Write-Log 'calling wizard...'
    $hr = [PicPwdWizardEntry]::Run($form.Handle, 0)
    Write-Log ("wizard returned 0x{0:X8}" -f $hr)

    if ($hr -eq 0) {
        $sid = $id.User.Value
        $bg = "C:\ProgramData\Microsoft\Windows\SystemData\$sid\ReadOnly\PicturePassword\background.png"
        if (Test-Path -LiteralPath $bg) {
            Write-Log ("verify: OK, background.png exists ({0} bytes)" -f (Get-Item -LiteralPath $bg).Length)
        } else {
            Write-Log 'verify: background.png NOT found (registration may not be complete)'
        }
        $regKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\LogonUI\PicturePassword\$sid"
        if (Test-Path -LiteralPath $regKey) { Write-Log 'verify: OK, HKLM PicturePassword key exists' }
        else { Write-Log 'verify: HKLM PicturePassword key NOT found' }
        Write-Log 'next: Settings > Accounts > Sign-in options now shows Picture password (Change / Delete). Lock with Win+L to test.'
    } else {
        Write-Log ("hint: HRESULT 0x{0:X8} - see SKILL.md troubleshooting" -f $hr)
    }
    exit $hr
} catch {
    Write-Log ('ERROR: ' + $_.Exception.Message)
    exit 1
} finally {
    if ($form) { try { $form.Close() } catch { } }
}
