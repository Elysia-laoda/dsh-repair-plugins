$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Write-Output "=== A. Win11-Lab disk reference after merge ==="
Select-String -Path "D:\VMs\Win11-Lab\Win11-Lab.vmx" -Pattern "^nvme0:0\.|^sata0:0\.|^memsize|^numvcpus|^cpuid.coresPerSocket" |
    ForEach-Object { Write-Output ("  " + $_.Line) }

Write-Output ""
Write-Output "=== B. CPU core efficiency classes (P-core vs E-core) ==="
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class CpuSets {
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool GetSystemCpuSetInformation(IntPtr info, uint bufLen, out uint retLen, IntPtr proc, uint flags);
}
"@

$size = 65536
$buf = [System.Runtime.InteropServices.Marshal]::AllocHGlobal($size)
try {
    $retLen = [uint32]0
    $ok = [CpuSets]::GetSystemCpuSetInformation($buf, [uint32]$size, [ref]$retLen, [IntPtr]::Zero, 0)
    if (-not $ok) {
        Write-Output ("  GetSystemCpuSetInformation failed, err=" + [System.Runtime.InteropServices.Marshal]::GetLastWin32Error())
    } else {
        Write-Output ("  returned {0} bytes" -f $retLen)
        $bytes = New-Object byte[] $retLen
        [System.Runtime.InteropServices.Marshal]::Copy($buf, $bytes, 0, [int]$retLen)

        $rows = @()
        $off = 0
        while ($off + 32 -le $bytes.Length) {
            $entrySize = [BitConverter]::ToUInt32($bytes, $off)
            $type      = [BitConverter]::ToInt32($bytes, $off + 4)
            if ($entrySize -lt 32) { break }
            if ($type -eq 0) {   # CpuSet
                $grp  = [BitConverter]::ToUInt16($bytes, $off + 12)
                # SYSTEM_CPU_SET_INFORMATION offset map:
                #   +14 LogicalProcessorIndex  +15 CoreIndex  +16 LastLevelCacheIndex
                #   +17 NumaNodeIndex          +18 EfficiencyClass
                #   +19 Flags (bit0 = Parked)
                # An earlier revision read EfficiencyClass at +17 and Parked at +18 (off by one).
                $lpi  = $bytes[$off + 14]   # LogicalProcessorIndex
                $core = $bytes[$off + 15]   # CoreIndex
                $eff  = $bytes[$off + 18]   # EfficiencyClass
                $parked = ($bytes[$off + 19] -band 0x1) -ne 0
                $rows += [pscustomobject]@{ LP = $lpi; Core = $core; EffClass = $eff; Group = $grp; Parked = $parked }
            }
            $off += [int]$entrySize
        }

        $rows = $rows | Sort-Object Group, LP
        Write-Output "  LP  Core  EffClass  Parked"
        foreach ($r in $rows) {
            Write-Output ("  {0,2}  {1,4}  {2,8}  {3}" -f $r.LP, $r.Core, $r.EffClass, $r.Parked)
        }

        Write-Output ""
        Write-Output "  summary by EfficiencyClass:"
        $rows | Group-Object EffClass | Sort-Object Name | ForEach-Object {
            $lps = ($_.Group.LP | Sort-Object) -join ","
            Write-Output ("    EffClass {0} : {1,2} logical CPUs  -> LP {2}" -f $_.Name, $_.Count, $lps)
        }
        Write-Output ""
        Write-Output "  NOTE: the P-core set is the group whose cores each carry 2 logical processors (SMT);"
        Write-Output "        on Intel hybrid parts the P-core set reports the higher EfficiencyClass."
    }
} finally {
    [System.Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
}

Write-Output ""
Write-Output "=== C. host totals ==="
$cpu = Get-CimInstance Win32_Processor
Write-Output ("  {0}  cores={1} threads={2}" -f $cpu.Name, $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
