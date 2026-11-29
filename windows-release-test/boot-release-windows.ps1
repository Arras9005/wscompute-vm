# 在普通 Windows 账号下，启动已解包的两个公开发布文件；每一轮都使用同一块临时工作盘。
# RunDir 由调用方提供。只将 result.txt 的状态、计时和固定诊断码作为结果公开。
param(
    [Parameter(Mandatory)][string]$QemuDir,
    [Parameter(Mandatory)][string]$ImageDir,
    [Parameter(Mandatory)][string]$RunDir
)
$ErrorActionPreference = 'Stop'
$QemuDir = (Resolve-Path -LiteralPath $QemuDir).Path
$ImageDir = (Resolve-Path -LiteralPath $ImageDir).Path
$RunDir = (Resolve-Path -LiteralPath $RunDir).Path
if (Get-ChildItem -Force -LiteralPath $RunDir) { throw 'RunDir must be empty' }

$result = Join-Path $RunDir 'result.txt'
$temp = Join-Path $RunDir ([Guid]::NewGuid().ToString('N'))
$workDisk = Join-Path $temp 'work.qcow2'
$stage = 'prepare'
$success = $false
$previousMachineId = ''

function Note([string]$Line) {
    Add-Content -LiteralPath $result -Value $Line -Encoding utf8
}
function Run-Tool([string]$File, [string[]]$Arguments, [int]$TimeoutSec) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = Join-Path $QemuDir $File
    $info.WorkingDirectory = $temp
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardError = $true
    $info.RedirectStandardOutput = $true
    foreach ($arg in $Arguments) { $info.ArgumentList.Add($arg) }
    $p = [Diagnostics.Process]::Start($info)
    try {
        $stderr = $p.StandardError.ReadToEndAsync()
        $stdout = $p.StandardOutput.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            Note "timeout_seconds=$TimeoutSec"
            throw 'timeout'
        }
        $null = $stdout.GetAwaiter().GetResult()
        return @{ Code = $p.ExitCode; ErrorText = $stderr.GetAwaiter().GetResult() }
    } finally {
        if (-not $p.HasExited) { $p.Kill($true); $p.WaitForExit() }
        $p.Dispose()
    }
}

function Boot([int]$Index, [string]$Accel) {
    $serial = "console-$Index-$Accel.log"
    $sys = (Join-Path $ImageDir 'system.img').Replace(',', ',,')
    $argsList = @(
        '-L', (Join-Path $QemuDir 'share'), '-nodefaults', '-no-user-config',
        '-display', 'none', '-vga', 'none', '-monitor', 'none', '-parallel', 'none', '-nic', 'none', '-no-reboot',
        '-machine', 'q35', '-accel', $Accel, '-smp', '2', '-m', '1024',
        '-kernel', (Join-Path $ImageDir 'vmlinuz'), '-initrd', (Join-Path $ImageDir 'initrd.img'),
        '-append', 'console=ttyS0 panic=1 wscompute.test=normal',
        '-drive', "if=none,id=sys,file=$sys,format=raw,readonly=on",
        '-device', 'virtio-blk-pci,drive=sys,serial=wscompute-sys',
        '-drive', "if=none,id=work,file=$($workDisk.Replace(',', ',,')),format=qcow2,discard=unmap,cache=writeback",
        '-device', 'virtio-blk-pci,drive=work,serial=wscompute-work',
        '-device', 'virtio-serial-pci', '-chardev', 'null,id=agent',
        '-device', 'virtserialport,chardev=agent,name=org.wscompute.agent',
        '-fw_cfg', 'name=opt/org.wscompute/seed,file=seed.bin', '-device', 'virtio-rng-pci',
        '-smbios', 'type=1,manufacturer=wscompute,product=compute,serial=compute',
        '-uuid', '3f6b2c7e-1d4a-4c59-9b2e-5a1f0c7d8e91', '-rtc', 'base=utc', '-serial', "file:$serial"
    )
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $execution = Run-Tool 'qemu-system-x86_64.exe' $argsList 600
    Note "boot_${Index}_${Accel}_elapsed_ms=$($timer.ElapsedMilliseconds)"
    $output = Join-Path $temp $serial
    if ($execution.Code -ne 0) {
        Note "boot_${Index}_${Accel}_exit=$($execution.Code)"
        # 只在尚未进入 guest 且 QEMU 明确报告 WHPX 初始化失败时用 TCG 再试。
        $reason = switch -Regex ($execution.ErrorText) {
            '(?i)no accelerator found|invalid accelerator whpx' { 'whpx-missing'; break }
            '(?i)failed to initialize whpx|whpx: no accelerator is operational|whpx: failed to (create|setup) partition|whpx:.*(not available|not present)' { 'whpx-init'; break }
            default { '' }
        }
        if ($Index -eq 1 -and $Accel -eq 'whpx' -and $reason -and
            (-not (Test-Path -LiteralPath $output) -or (Get-Item -LiteralPath $output).Length -eq 0)) {
            Note "whpx_unavailable=$reason"
            return $false
        }
        throw 'QEMU exited unsuccessfully'
    }

    $seen = @{}
    foreach ($line in [IO.File]::ReadLines($output)) {
        if ($line -cmatch '^SMOKE ([a-z_]+)=(.*)$') {
            $key = $Matches[1]
            if ($seen.ContainsKey($key)) { throw 'duplicate smoke line' }
            $seen[$key] = $Matches[2].Trim()
        }
    }
    $state = if ($Index -eq 1) { 'new' } else { 'clean' }
    $expected = [ordered]@{
        mode='normal'; hostname='compute'; ifaces='lo'; dmi_vendor='wscompute'; dmi_product='compute';
        dmi_serial='compute'; dmi_uuid='3f6b2c7e-1d4a-4c59-9b2e-5a1f0c7d8e91';
        disk_serials='wscompute-sys,wscompute-work'; cpus='2'; root_fs='overlay'; home_fs='ext4';
        work_state=$state; sudo='none'; dev_uid='1000'; seed_root='32'; seed_mode='400'; seed_dev='denied';
        dns='fail'; net='fail'; python='42'; gcc='ok'; lang_zh='0'; apt_leftover='0'; resolv='none';
        boots=[string]$Index; done='yes'
    }
    foreach ($key in $expected.Keys) {
        if ($seen[$key] -cne $expected[$key]) {
            Note "boot_${Index}_failed_check=$key"
            throw 'guest check failed'
        }
    }
    if ($seen.machine_id -cnotmatch '^[0-9a-f]{32}$' -or $seen.machine_id -ceq $script:previousMachineId) {
        Note "boot_${Index}_failed_check=machine_id"
        throw 'machine-id check failed'
    }
    $script:previousMachineId = $seen.machine_id
    Note "boot_${Index}=pass accel=$Accel work=$state count=$Index interfaces=lo"
    return $true
}

try {
    $stage = 'check-account'
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    # 同时拒绝已提升的管理员和使用 UAC 过滤令牌的管理员。
    if ($identity.Groups.Value -contains 'S-1-5-32-544') { throw 'administrator token' }
    Note 'account=standard'
    $stage = 'initialize-disk'
    $null = [IO.Directory]::CreateDirectory($temp)
    $seed = [byte[]]::new(32)
    [Security.Cryptography.RandomNumberGenerator]::Fill($seed)
    [IO.File]::WriteAllBytes((Join-Path $temp 'seed.bin'), $seed)
    if ((Run-Tool 'qemu-img.exe' @('create','-q','-f','qcow2',$workDisk,'4G') 30).Code -ne 0) {
        throw 'creating work disk failed'
    }
    $stage = 'boot-1'
    $accel = 'whpx'
    if (-not (Boot 1 $accel)) {
        $accel = 'tcg'
        $null = Boot 1 $accel
    }
    $stage = 'boot-2'
    $null = Boot 2 $accel
    $success = $true
} catch {
    Note "failed_stage=$stage"
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
if ($success) { Note 'result=pass'; exit 0 }
Note 'result=fail'
exit 1
