$ErrorActionPreference = 'Continue'
$exe = 'C:\Users\27096\AppData\Local\Temp\smt\bin\smartctl.exe'
$out = 'D:\ZCodeprojecttt\tools\ssdverify\logs\smartctl.log'

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object Security.Principal.WindowsPrincipal($id)

Set-Content -Path $out -Value ("=== smartctl probe at " + (Get-Date -Format o) + " ===") -Encoding UTF8
Add-Content -Path $out -Value ("user      : " + $id.Name)
Add-Content -Path $out -Value ("elevated  : " + $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))
Add-Content -Path $out -Value ("exe exists: " + (Test-Path $exe))
Add-Content -Path $out -Value ""

Add-Content -Path $out -Value "##### smartctl --scan #####"
& $exe --scan 2>&1 | Add-Content -Path $out
Add-Content -Path $out -Value ""

foreach ($d in @('sntrealtek', 'sat', 'scsi', 'nvme')) {
    Add-Content -Path $out -Value ("##### -d " + $d + " -a /dev/sdb #####")
    & $exe -d $d -a /dev/sdb 2>&1 | Add-Content -Path $out
    Add-Content -Path $out -Value ""
}

Add-Content -Path $out -Value "##### done #####"
