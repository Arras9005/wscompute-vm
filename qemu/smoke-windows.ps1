# 在 Windows 上核对精简版 QEMU（envBuilder 设计 30 十七·2）：
#   1 能运行、有 whpx 和 tcg；2 用 AF_UNIX 套接字开管理口（QMP）和通道（virtio 串口），算力站连得上；
#   3 看一下 WHPX 在这台机器上能不能用（GitHub 的测试机多半不能，只记录）。
# 用法：pwsh qemu/smoke-windows.ps1 <QEMU 目录> <日志目录>
param([string]$QemuDir, [string]$Logs)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Logs | Out-Null
$exe = Join-Path $QemuDir 'qemu-system-x86_64.exe'
$share = Join-Path $QemuDir 'share'
$fail = 0
function Check($ok, $what) { if ($ok) { "  ✓ $what" } else { "  ✗ $what"; $script:fail = 1 } }

$ver = & $exe -version 2>&1 | Out-String
$ver | Set-Content (Join-Path $Logs 'version.txt')
Check ($ver -match 'QEMU emulator version') "能运行：$(($ver -split "`n")[0])"
$acc = & $exe -accel help 2>&1 | Out-String
$acc | Set-Content (Join-Path $Logs 'accel.txt')
Check ($acc -match 'whpx') '有 whpx'
Check ($acc -match 'tcg') '有 tcg'

# 路径要短、纯英文：Windows 的 AF_UNIX 路径有长度上限（约 108 字节）
$run = 'C:\wscq'
Remove-Item -Recurse -Force $run -ErrorAction SilentlyContinue
New-Item -ItemType Directory $run | Out-Null
$qmp = Join-Path $run 'qmp.sock'; $agent = Join-Path $run 'agent.sock'
$qargs = @('-L', $share, '-nodefaults', '-no-user-config', '-display', 'none', '-nic', 'none', '-machine', 'q35', '-accel', 'tcg', '-S',
    '-device', 'virtio-serial-pci', '-chardev', "socket,id=agent,path=$agent,server=on,wait=off",
    '-device', 'virtserialport,chardev=agent,name=org.wscompute.agent', '-qmp', "unix:$qmp,server=on,wait=off")
$p = Start-Process -PassThru -NoNewWindow -FilePath $exe -ArgumentList $qargs `
    -RedirectStandardError (Join-Path $Logs 'qemu-stderr.txt') -RedirectStandardOutput (Join-Path $Logs 'qemu-stdout.txt')
for ($i = 0; $i -lt 100 -and -not ((Test-Path $qmp) -and (Test-Path $agent)); $i++) { Start-Sleep -Milliseconds 100 }
Check ((Test-Path $qmp) -and (Test-Path $agent)) 'QEMU 建好了两个 AF_UNIX 套接字'

function Connect-Unix($path) {
    $s = [System.Net.Sockets.Socket]::new([System.Net.Sockets.AddressFamily]::Unix, [System.Net.Sockets.SocketType]::Stream, [System.Net.Sockets.ProtocolType]::Unspecified)
    $s.ReceiveTimeout = 5000
    $s.Connect([System.Net.Sockets.UnixDomainSocketEndPoint]::new($path))
    return $s
}
function Read-Line($s) {
    $buf = New-Object byte[] 65536; $n = $s.Receive($buf); return [Text.Encoding]::UTF8.GetString($buf, 0, $n)
}
try {
    $q = Connect-Unix $qmp
    $greet = Read-Line $q
    Check ($greet -match '"QMP"') 'QMP 打招呼'
    $null = $q.Send([Text.Encoding]::UTF8.GetBytes('{"execute":"qmp_capabilities"}' + "`n")); $null = Read-Line $q
    $null = $q.Send([Text.Encoding]::UTF8.GetBytes('{"execute":"query-status"}' + "`n")); $st = Read-Line $q
    Check ($st -match '"status"') "QMP 回答状态：$($st.Trim())"
    $a = Connect-Unix $agent
    Check $a.Connected '连上了通道（virtio 串口）的套接字'
    $a.Close()
    $null = $q.Send([Text.Encoding]::UTF8.GetBytes('{"execute":"quit"}' + "`n"))
    $q.Close()
} catch { Check $false "连套接字出错：$_" }
if (-not $p.WaitForExit(10000)) { $p.Kill(); Check $false 'QEMU 没有按 quit 退出' } else { Check $true 'QEMU 按 quit 退出' }

# WHPX 在这台机器上能不能用：只记录（GitHub 的 Windows 测试机多半没有嵌套虚拟化）
$w = Start-Process -PassThru -NoNewWindow -FilePath $exe -ArgumentList @('-L', $share, '-nodefaults', '-display', 'none', '-machine', 'q35', '-accel', 'whpx', '-S') `
    -RedirectStandardError (Join-Path $Logs 'whpx-stderr.txt') -RedirectStandardOutput (Join-Path $Logs 'whpx-stdout.txt')
if ($w.WaitForExit(8000)) { "  · WHPX：QEMU 退出（$($w.ExitCode)）：$((Get-Content (Join-Path $Logs 'whpx-stderr.txt') -Raw))" } else { $w.Kill(); '  · WHPX：能用（QEMU 起来了）' }
Remove-Item -Recurse -Force $run -ErrorAction SilentlyContinue
exit $fail
