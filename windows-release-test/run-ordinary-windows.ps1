# 在一次性的 GitHub Windows 测试机上，以独立的普通账号开公开发布的虚拟机。
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QemuDir,
    [Parameter(Mandatory)][string]$ImageDir,
    [Parameter(Mandatory)][string]$Logs,
    [switch]$UnicodePaths
)
$ErrorActionPreference = 'Stop'
$reportDir = (New-Item -ItemType Directory -Force $Logs).FullName
$name = 'wsv' + [guid]::NewGuid().ToString('N').Substring(0, 10)
$base = Join-Path $env:ProgramFiles $name
if ($UnicodePaths) { $base += '-中文目录' }
$run = Join-Path $base 'work'
$report = Join-Path $reportDir 'result.txt'
$phase = 'setup'
$user = $null
$baseCreated = $false
$child = $null
$secure = $null
$diagnostics = @()
$haveReport = $false
$passed = $false
$clean = $true

try {
    New-Item -ItemType Directory $base | Out-Null
    $baseCreated = $true
    $password = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)) + 'aA1!'
    $secure = ConvertTo-SecureString $password -AsPlainText -Force
    $user = New-LocalUser -Name $name -Password $secure
    $password = $null
    $sid = $user.SID.Value
    $phase = 'ordinary-group'
    $users = Get-LocalGroup -SID 'S-1-5-32-545'
    if (!(Get-LocalGroupMember -Group $users -Member $user -ErrorAction SilentlyContinue)) {
        Add-LocalGroupMember -Group $users -Member $user
    }
    $phase = 'acl'
    # 不继承宿主配置。普通账号只能读取程序、固件和只读系统盘，只能在 work 里写。
    icacls $base /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*${sid}:(OI)(CI)RX" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'acl' }
    New-Item -ItemType Directory $run | Out-Null
    icacls $run /grant:r "*${sid}:(OI)(CI)M" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'acl' }

    $phase = 'copy'
    Copy-Item -LiteralPath $QemuDir -Destination (Join-Path $base 'qemu') -Recurse
    Copy-Item -LiteralPath $ImageDir -Destination (Join-Path $base 'image') -Recurse
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'boot-release-windows.ps1') -Destination (Join-Path $base 'boot.ps1')

    $phase = 'ordinary-logon'
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = (Get-Command pwsh.exe -CommandType Application | Select-Object -First 1).Source
    $start.Domain = '.'
    $start.UserName = $name
    $start.Password = $secure
    $start.LoadUserProfile = $true
    $start.UseShellExecute = $false
    $start.WorkingDirectory = $base
    $start.Arguments = '-NoLogo -NoProfile -NonInteractive -File boot.ps1 -QemuDir qemu -ImageDir image -RunDir work'
    $child = [Diagnostics.Process]::Start($start)
    $phase = 'run'
    if (!$child.WaitForExit(25 * 60 * 1000)) {
        $phase = 'timeout'
        throw 'timeout'
    }

    $phase = 'report'
    $summary = Get-Item -LiteralPath (Join-Path $run 'result.txt')
    if (($summary.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $summary.Length -gt 8192) { throw 'summary' }
    $records = @(Get-Content -LiteralPath $summary.FullName)
    $allow = '^(account=standard|boot_[12]_(whpx|tcg)_(elapsed_ms|exit)=-?[0-9]+|whpx_unavailable=(whpx-init|whpx-missing)|boot_[12]_failed_check=[a-z_]+|timeout_seconds=[0-9]+|failed_stage=(check-account|initialize-disk|boot-1|boot-2)|boot_[12]=pass accel=(whpx|tcg) work=(new|clean) count=[12] interfaces=lo|result=(pass|fail))$'
    if (!$records.Count -or @($records | Where-Object { $_ -cnotmatch $allow }).Count) { throw 'invalid summary' }
    Set-Content -LiteralPath $report -Value $records
    $haveReport = $true
    $passed = $child.ExitCode -eq 0 -and $records -ccontains 'result=pass'
} catch {
    # 仅转交数值错误码，原始异常可能带临时账号或本地路径。
    $cause = $_.Exception.GetBaseException()
    $diagnostics = @("hresult=$($cause.HResult)")
    if ($cause -is [ComponentModel.Win32Exception]) {
        $diagnostics += "win32_error=$($cause.NativeErrorCode)"
    }
    Write-Host "release check failed at $phase"
} finally {
    if ($child) {
        try {
            if (!$child.HasExited) { $child.Kill($true); $null = $child.WaitForExit(10000) }
        } catch { $clean = $false }
        $child.Dispose()
    }
    if ($secure) { $secure.Dispose() }
    if ($user) {
        try {
            # 若任务超时，终止该测试账号自己的 QEMU；不要匹配别的用户的虚拟机。
            Get-CimInstance Win32_Process -Filter "Name = 'qemu-system-x86_64.exe' OR Name = 'qemu-img.exe'" | ForEach-Object {
                $owner = Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid
                if ($owner.Sid -eq $user.SID.Value) {
                    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
                }
            }
            $profile = Get-CimInstance Win32_UserProfile -Filter "SID = '$($user.SID.Value)'"
            if ($profile) {
                for ($retry = 0; $retry -lt 10; $retry++) {
                    try { $profile | Remove-CimInstance; break }
                    catch {
                        if ($retry -eq 9) { throw }
                        Start-Sleep -Seconds 1
                    }
                }
            }
        } catch { $clean = $false }
        try { Remove-LocalUser -SID $user.SID } catch { $clean = $false }
    }
    if ($baseCreated) {
        try { Remove-Item -LiteralPath $base -Force -Recurse } catch { $clean = $false }
    }
}
if (!$haveReport) { Set-Content -LiteralPath $report -Value (@("wrapper=$phase-failed") + $diagnostics) }
if (!$clean) { Add-Content -LiteralPath $report -Value 'cleanup=failed' }
if (!$passed -or !$clean) { exit 1 }
exit 0
