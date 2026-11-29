# MinGW links its default process manifest into both programs. Keep the UAC and
# compatibility declarations and make narrow argv/Win32 paths agree with GLib.
param([Parameter(Mandatory)][string]$QemuDir)
$ErrorActionPreference = 'Stop'
$dir = (Resolve-Path -LiteralPath $QemuDir).Path
$sdk = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' KitsRoot10
$mt = Get-ChildItem -LiteralPath (Join-Path $sdk 'bin') -Directory |
    Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending |
    ForEach-Object { Join-Path $_.FullName 'x64\mt.exe' } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (!$mt) { throw 'The Windows 10 or 11 SDK manifest tool is required' }

$asm1 = 'urn:schemas-microsoft-com:asm.v1'
$asm3 = 'urn:schemas-microsoft-com:asm.v3'
$smi = 'http://schemas.microsoft.com/SMI/2019/WindowsSettings'
$tmp = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ('qemu-manifest-' + [guid]::NewGuid().ToString('N')))
try {
    foreach ($name in 'qemu-img.exe', 'qemu-system-x86_64.exe') {
        $exe = Join-Path $dir $name
        $xml = Join-Path $tmp.FullName "$name.manifest"
        & $mt -nologo "-inputresource:$exe;#1" "-out:$xml"
        if ($LASTEXITCODE) { throw "Could not read the manifest of $name" }
        $doc = [xml]::new()
        $doc.PreserveWhitespace = $true
        $doc.Load($xml)
        $root = $doc.DocumentElement
        if ($root.LocalName -ne 'assembly' -or $root.NamespaceURI -ne $asm1 -or
            $doc.GetElementsByTagName('requestedExecutionLevel', $asm3).Item(0).level -ne 'asInvoker') {
            throw "Unexpected upstream manifest in $name"
        }
        $app = $root['application', $asm3]
        if ($null -eq $app) { $app = $root.AppendChild($doc.CreateElement('application', $asm3)) }
        $settings = $app['windowsSettings', $asm3]
        if ($null -eq $settings) { $settings = $app.AppendChild($doc.CreateElement('windowsSettings', $asm3)) }
        $cp = $settings['activeCodePage', $smi]
        if ($null -eq $cp) {
            $cp = $settings.AppendChild($doc.CreateElement('activeCodePage', $smi))
            $cp.InnerText = 'UTF-8'
        } elseif ($cp.InnerText -cne 'UTF-8') { throw "Conflicting activeCodePage in $name" }
        $doc.Save($xml)
        & $mt -nologo -manifest $xml "-outputresource:$exe;#1"
        if ($LASTEXITCODE) { throw "Could not embed the manifest in $name" }
        & $mt -nologo "-inputresource:$exe;#1" "-out:$xml"
        if ($LASTEXITCODE) { throw "Could not verify the manifest of $name" }
        $doc.Load($xml)
        $cp = $doc.DocumentElement['application', $asm3]['windowsSettings', $asm3]['activeCodePage', $smi]
        if ($cp.InnerText -cne 'UTF-8') { throw "UTF-8 process code page missing in $name" }
    }
} finally {
    Remove-Item -LiteralPath $tmp.FullName -Recurse -Force
}
