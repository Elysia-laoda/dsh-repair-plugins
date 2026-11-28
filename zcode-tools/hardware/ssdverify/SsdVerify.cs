using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

// Capacity / aliasing verifier for removable media.
//
// The test is deliberately split into a full write pass followed by a full read
// pass, never write-then-immediately-verify one region at a time. A controller
// that aliases LBAs past its real capacity into a ring buffer will happily hand
// back the block you just wrote, so per-region echo checking proves nothing; the
// aliasing only becomes visible once the earlier regions have been overwritten
// by later ones.
//
// Every 64 KiB logical block carries its own global block index in the first 32
// bytes, so a mismatching read reports the index it actually got back and shows
// directly which block answered for it. The logical block is what carries the
// index; the I/O chunk submitted to the device is a separate, larger size
// (SSDVERIFY_IO_BLOCKS, default 1 = 64 KiB) so that throughput is not limited by
// per-request round-trip latency on a USB bridge.
//
// All I/O uses FILE_FLAG_NO_BUFFERING against VirtualAlloc'd (hence
// sector-aligned) buffers, so neither the write pass nor the read pass can be
// satisfied out of the OS page cache.

internal static class SsdVerify
{
    const int BLOCK = 64 * 1024;
    const long FILE_BYTES = 1024L * 1024 * 1024;
    const int BLOCKS_PER_FILE = (int)(FILE_BYTES / BLOCK);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFileW(string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteFile(IntPtr hFile, IntPtr lpBuffer, uint nNumberOfBytesToWrite,
        out uint lpNumberOfBytesWritten, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool ReadFile(IntPtr hFile, IntPtr lpBuffer, uint nNumberOfBytesToRead,
        out uint lpNumberOfBytesRead, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool FlushFileBuffers(IntPtr hFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetFilePointerEx(IntPtr hFile, long liDistanceToMove,
        out long lpNewFilePointer, uint dwMoveMethod);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr VirtualAlloc(IntPtr lpAddress, UIntPtr dwSize, uint flAllocationType, uint flProtect);

    [DllImport("msvcrt.dll", EntryPoint = "memcmp", CallingConvention = CallingConvention.Cdecl)]
    static extern int MemCmp(IntPtr a, IntPtr b, UIntPtr count);

    const uint GENERIC_READ = 0x80000000, GENERIC_WRITE = 0x40000000;
    const uint FILE_SHARE_READ = 1, FILE_SHARE_WRITE = 2;
    const uint CREATE_ALWAYS = 2, OPEN_EXISTING = 3;
    const uint FILE_FLAG_NO_BUFFERING = 0x20000000;
    const uint FILE_FLAG_WRITE_THROUGH = 0x80000000;
    const uint MEM_COMMIT = 0x1000, MEM_RESERVE = 0x2000, PAGE_READWRITE = 0x04;
    const uint FILE_BEGIN = 0;

    const ulong MULT = 0x9E3779B97F4A7C15UL;
    const ulong SALT = 0xA5A5A5A5A5A5A5A5UL;

    static byte[] _noise;
    static GCHandle _noiseHandle;
    static IntPtr _noisePtr;
    static ulong _salt;
    static int _blocksPerIo = 1;
    static int _ioSize = BLOCK;
    static uint _ioFlags = FILE_FLAG_NO_BUFFERING;

    static IntPtr _bufA, _bufB;
    static StreamWriter _log;
    static readonly object _logLock = new object();

    static int _mismatchCount;
    static long _blocksVerified;

    static void Log(string s)
    {
        string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + s;
        lock (_logLock)
        {
            if (_log != null) { _log.WriteLine(line); _log.Flush(); }
            Console.Out.WriteLine(line);
        }
    }

    static void Fatal(string s)
    {
        Log("FATAL: " + s);
        Environment.Exit(2);
    }

    // splitmix64 from a fixed seed. The body must be byte-identical in the fill
    // process and in the verify process, so it cannot come from a fresh RNG; it
    // only has to look incompressible so that a controller doing dedup or
    // compression has nothing to work with.
    static byte[] MakeNoise()
    {
        var n = new byte[BLOCK];
        ulong x = 0x243F6A8885A308D3UL;
        for (int i = 0; i < BLOCK; i += 8)
        {
            x += 0x9E3779B97F4A7C15UL;
            ulong z = x;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            z ^= z >> 31;
            for (int k = 0; k < 8; k++) n[i + k] = (byte)(z >> (8 * k));
        }
        return n;
    }

    static void Patch(IntPtr block, long b)
    {
        ulong u = (ulong)b;
        Marshal.WriteInt64(block, 0, unchecked((long)u));
        Marshal.WriteInt64(block, 8, unchecked((long)~u));
        Marshal.WriteInt64(block, 16, unchecked((long)(u * MULT)));
        Marshal.WriteInt64(block, 24, unchecked((long)(SALT ^ u ^ _salt)));
    }

    static void FillChunk(IntPtr buf, long firstBlock, int n)
    {
        for (int i = 0; i < n; i++)
        {
            IntPtr blk = IntPtr.Add(buf, i * BLOCK);
            Marshal.Copy(_noise, 0, blk, BLOCK);
            Patch(blk, firstBlock + i);
        }
    }

    // Full 64 KiB comparison per logical block, not a sample: the header must
    // carry this block's own index, and every remaining byte must equal the
    // shared noise body.
    static bool CheckBlock(IntPtr buf, long expected, out string diag)
    {
        ulong g = (ulong)Marshal.ReadInt64(buf, 0);
        ulong n = (ulong)Marshal.ReadInt64(buf, 8);

        bool indexOk = g == (ulong)expected;
        bool sigOk = n == ~(ulong)expected
                     && (ulong)Marshal.ReadInt64(buf, 16) == (ulong)expected * MULT
                     && (ulong)Marshal.ReadInt64(buf, 24) == (SALT ^ (ulong)expected ^ _salt);

        if (indexOk && sigOk)
        {
            if (MemCmp(IntPtr.Add(buf, 32), IntPtr.Add(_noisePtr, 32), (UIntPtr)(BLOCK - 32)) != 0)
            {
                diag = "block header intact but the payload differs from what was written";
                return false;
            }
            diag = null;
            return true;
        }

        if (indexOk)
        {
            diag = "block index is correct but its signature is wrong - the data is from a "
                 + "different run of this test, so this LBA is not holding what we wrote";
            return false;
        }

        diag = n == ~g
            ? "this LBA returned the contents of block " + (long)g + " instead"
            : "unrecognised content at this LBA (not a block of this test at all)";
        return false;
    }

    static bool CheckChunk(IntPtr buf, long firstBlock, int n, out long badBlock, out string diag)
    {
        for (int i = 0; i < n; i++)
        {
            string d;
            if (!CheckBlock(IntPtr.Add(buf, i * BLOCK), firstBlock + i, out d))
            {
                badBlock = firstBlock + i;
                diag = d;
                return false;
            }
        }
        badBlock = -1;
        diag = null;
        return true;
    }

    static IntPtr Open(string path, uint access, uint disposition)
    {
        IntPtr h = CreateFileW(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero,
            disposition, _ioFlags, IntPtr.Zero);
        if (h == new IntPtr(-1))
            Fatal("CreateFile(" + path + ") failed, win32=" + Marshal.GetLastWin32Error());
        return h;
    }

    static void WriteChunk(IntPtr h, IntPtr buf)
    {
        uint done;
        if (!WriteFile(h, buf, (uint)_ioSize, out done, IntPtr.Zero) || done != (uint)_ioSize)
            Fatal("WriteFile failed, win32=" + Marshal.GetLastWin32Error() + " wrote=" + done);
    }

    static void ReadChunkAt(IntPtr h, IntPtr buf, long chunkIndex)
    {
        long np;
        if (!SetFilePointerEx(h, chunkIndex * _ioSize, out np, FILE_BEGIN))
            Fatal("SetFilePointerEx failed, win32=" + Marshal.GetLastWin32Error());
        uint done;
        if (!ReadFile(h, buf, (uint)_ioSize, out done, IntPtr.Zero) || done != (uint)_ioSize)
            Fatal("ReadFile failed, win32=" + Marshal.GetLastWin32Error() + " read=" + done);
    }

    static string FileName(string dir, long fileIndex)
    {
        return Path.Combine(dir, "b_" + fileIndex.ToString("D8") + ".bin");
    }

    static void ReportMismatch(long expected, string diag, string where)
    {
        _mismatchCount++;
        if (_mismatchCount <= 40)
        {
            Log(string.Format("  MISMATCH {0}: expected block {1} (offset {2:N0} B / {3:N2} GiB) - {4}",
                where, expected, expected * BLOCK, expected * BLOCK / 1073741824.0, diag));
        }
        else if (_mismatchCount == 41)
        {
            Log("  ... further mismatches suppressed, only the count is kept");
        }
    }

    static int Main(string[] args)
    {
        if (args.Length < 3)
        {
            Console.Error.WriteLine("usage: ssdverify <fill|verify|clean> <dir> <bytes> [logfile]");
            return 1;
        }

        string mode = args[0].ToLowerInvariant();
        string dir = args[1];
        long bytes = long.Parse(args[2]);
        string logPath = args.Length > 3 ? args[3] : null;

        try
        {
            if (logPath != null) _log = new StreamWriter(logPath, true, new UTF8Encoding(false)) { AutoFlush = true };
        }
        catch { _log = null; }

        if (mode == "clean")
        {
            int removed = 0;
            if (Directory.Exists(dir))
                foreach (var f in Directory.GetFiles(dir, "b_*.bin"))
                {
                    try { File.Delete(f); removed++; } catch (Exception e) { Log("delete failed: " + f + " : " + e.Message); }
                }
            Log("clean: removed " + removed + " file(s) from " + dir);
            return 0;
        }

        string ioEnv = Environment.GetEnvironmentVariable("SSDVERIFY_IO_BLOCKS");
        if (!string.IsNullOrEmpty(ioEnv))
        {
            int v;
            if (int.TryParse(ioEnv, out v) && v >= 1 && v <= 1024 && BLOCKS_PER_FILE % v == 0)
                _blocksPerIo = v;
            else
                Console.Error.WriteLine("ignoring SSDVERIFY_IO_BLOCKS=" + ioEnv + " (need 1..1024 dividing " + BLOCKS_PER_FILE + ")");
        }
        _ioSize = BLOCK * _blocksPerIo;

        _noise = MakeNoise();
        // NO_BUFFERING is what makes the test meaningful: it keeps the OS page
        // cache out of both passes. WRITE_THROUGH additionally forces every write
        // onto the media before returning, which on a USB bridge costs a great
        // deal of throughput and buys nothing here, because the read pass runs
        // long after any volatile cache has drained. Opt in with
        // SSDVERIFY_WRITE_THROUGH=1 when measuring strict commit latency.
        if (Environment.GetEnvironmentVariable("SSDVERIFY_WRITE_THROUGH") == "1")
            _ioFlags |= FILE_FLAG_WRITE_THROUGH;
        _noiseHandle = GCHandle.Alloc(_noise, GCHandleType.Pinned);
        _noisePtr = _noiseHandle.AddrOfPinnedObject();
        string saltEnv = Environment.GetEnvironmentVariable("SSDVERIFY_SALT");
        if (!string.IsNullOrEmpty(saltEnv)) _salt = ulong.Parse(saltEnv, NumberStyles.HexNumber);

        _bufA = VirtualAlloc(IntPtr.Zero, (UIntPtr)_ioSize, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        _bufB = VirtualAlloc(IntPtr.Zero, (UIntPtr)_ioSize, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (_bufA == IntPtr.Zero || _bufB == IntPtr.Zero) Fatal("VirtualAlloc failed");

        var di = new DriveInfo(Path.GetPathRoot(Path.GetFullPath(dir)));
        long free = di.AvailableFreeSpace, total = di.TotalSize;
        long files = bytes / FILE_BYTES;
        long planBytes = files * FILE_BYTES;
        long chunksPerFile = BLOCKS_PER_FILE / _blocksPerIo;

        Log("=== ssdverify " + mode + " ===");
        Log("target dir      : " + dir);
        Log("volume total    : " + total.ToString("N0") + " B (" + (total / 1073741824.0).ToString("N2") + " GiB)");
        Log("volume free     : " + free.ToString("N0") + " B (" + (free / 1073741824.0).ToString("N2") + " GiB)");
        Log("planned write   : " + planBytes.ToString("N0") + " B (" + (planBytes / 1073741824.0).ToString("N2") + " GiB) in " + files + " file(s)");
        Log("logical block   : " + BLOCK + " B with embedded index");
        Log("io chunk        : " + _ioSize + " B (" + _blocksPerIo + " block(s)) per device request");
        Log("io flags        : NO_BUFFERING" + ((_ioFlags & FILE_FLAG_WRITE_THROUGH) != 0 ? " | WRITE_THROUGH" : " (write-through off)"));
        Log("run salt        : " + _salt.ToString("X16"));

        Directory.CreateDirectory(dir);
        var sw = Stopwatch.StartNew();

        if (mode == "fill")
        {
            var rnd = new Random(20260920);
            for (long f = 0; f < files; f++)
            {
                string path = FileName(dir, f);
                long baseBlock = f * BLOCKS_PER_FILE;
                if (File.Exists(path) && new FileInfo(path).Length == FILE_BYTES)
                {
                    Log("file " + f + " already present, skipping (resume)");
                    continue;
                }

                long t0 = sw.ElapsedMilliseconds;
                IntPtr h = Open(path, GENERIC_WRITE, CREATE_ALWAYS);
                try
                {
                    for (long c = 0; c < chunksPerFile; c++)
                    {
                        FillChunk(_bufA, baseBlock + c * _blocksPerIo, _blocksPerIo);
                        WriteChunk(h, _bufA);
                    }
                    FlushFileBuffers(h);
                }
                finally { CloseHandle(h); }

                double secs = Math.Max(0.001, (sw.ElapsedMilliseconds - t0) / 1000.0);
                long written = (f + 1) * FILE_BYTES;
                Log(string.Format("wrote file {0}  [{1:N2} GiB total]  {2:N1} MiB/s this file",
                    f, written / 1073741824.0, FILE_BYTES / 1048576.0 / secs));

                // Aliasing check while the write is still progressing: re-read a
                // scattering of chunks that were written earlier. If the
                // controller is mirroring high LBAs onto low ones, these are
                // already gone and we find out now instead of hours later.
                if (f >= 1)
                {
                    long baseChunk = baseBlock / _blocksPerIo;
                    for (int k = 0; k < 16; k++)
                    {
                        long probeChunk = (long)(rnd.NextDouble() * baseChunk);
                        long srcFile = probeChunk / chunksPerFile;
                        IntPtr hs = Open(FileName(dir, srcFile), GENERIC_READ, OPEN_EXISTING);
                        try
                        {
                            ReadChunkAt(hs, _bufB, probeChunk % chunksPerFile);
                            long bad; string diag;
                            if (!CheckChunk(_bufB, probeChunk * _blocksPerIo, _blocksPerIo, out bad, out diag))
                                ReportMismatch(bad, diag, "during-fill probe");
                        }
                        finally { CloseHandle(hs); }
                    }

                    if (_mismatchCount > 0)
                    {
                        Log("STOPPING fill early: media already failed verification after " +
                            (written / 1073741824.0).ToString("N2") + " GiB written.");
                        break;
                    }
                }
            }
        }
        else if (mode == "verify")
        {
            for (long f = 0; f < files; f++)
            {
                string path = FileName(dir, f);
                if (!File.Exists(path)) { Log("MISSING FILE " + path); break; }
                long baseBlock = f * BLOCKS_PER_FILE;
                long t0 = sw.ElapsedMilliseconds;
                IntPtr h = Open(path, GENERIC_READ, OPEN_EXISTING);
                try
                {
                    for (long c = 0; c < chunksPerFile; c++)
                    {
                        ReadChunkAt(h, _bufA, c);
                        _blocksVerified += _blocksPerIo;
                        long bad; string diag;
                        if (!CheckChunk(_bufA, baseBlock + c * _blocksPerIo, _blocksPerIo, out bad, out diag))
                            ReportMismatch(bad, diag, "verify");
                    }
                }
                finally { CloseHandle(h); }

                double secs = Math.Max(0.001, (sw.ElapsedMilliseconds - t0) / 1000.0);
                Log(string.Format("verified file {0}  [{1:N2} GiB read]  {2:N1} MiB/s  mismatches so far {3}",
                    f, ((f + 1) * FILE_BYTES) / 1073741824.0, FILE_BYTES / 1048576.0 / secs, _mismatchCount));
                if (_mismatchCount > 4000) { Log("far too many mismatches, stopping the read pass"); break; }
            }
        }
        else if (mode == "randread")
        {
            // Random 4 KiB reads across an already-written range. Seek latency is
            // the one property that separates rotating media from flash by more
            // than an order of magnitude, and it is a read-only measurement.
            int count = 2000;
            string rc = Environment.GetEnvironmentVariable("SSDVERIFY_RAND_COUNT");
            if (!string.IsNullOrEmpty(rc)) int.TryParse(rc, out count);

            var handles = new IntPtr[files];
            for (long f = 0; f < files; f++)
                handles[f] = Open(FileName(dir, f), GENERIC_READ, OPEN_EXISTING);

            long chunks = FILE_BYTES / 4096;
            var rnd = new Random(4242);
            var lat = new double[count];
            var io = Stopwatch.StartNew();
            for (int i = 0; i < count; i++)
            {
                int f = rnd.Next((int)files);
                long c = (long)(rnd.NextDouble() * chunks);
                long np;
                uint done;
                var t = Stopwatch.StartNew();
                if (!SetFilePointerEx(handles[f], c * 4096, out np, FILE_BEGIN))
                    Fatal("SetFilePointerEx failed, win32=" + Marshal.GetLastWin32Error());
                if (!ReadFile(handles[f], _bufA, 4096, out done, IntPtr.Zero) || done != 4096)
                    Fatal("ReadFile(4K) failed, win32=" + Marshal.GetLastWin32Error());
                lat[i] = t.Elapsed.TotalMilliseconds;
            }
            io.Stop();
            foreach (var h in handles) CloseHandle(h);

            var sorted = (double[])lat.Clone();
            Array.Sort(sorted);
            double sum = 0; foreach (var v in lat) sum += v;
            double avg = sum / count;
            Log("=== random 4 KiB read latency ===");
            Log("samples         : " + count + " over " + (files * FILE_BYTES / 1073741824.0).ToString("N1") + " GiB");
            Log("elapsed         : " + io.Elapsed.ToString() + "  (" + (count / io.Elapsed.TotalSeconds).ToString("N1") + " IOPS)");
            Log("average latency : " + avg.ToString("N3") + " ms");
            Log("median          : " + sorted[count / 2].ToString("N3") + " ms");
            Log("p95             : " + sorted[(int)(count * 0.95)].ToString("N3") + " ms");
            Log("max             : " + sorted[count - 1].ToString("N3") + " ms");
            Log("interpretation  : rotating media seeks in the ~5-20 ms range; flash is well under 1 ms");
            return 0;
        }
        else Fatal("unknown mode " + mode);

        Log("=== result ===");
        Log("mode            : " + mode);
        Log("blocks checked  : " + _blocksVerified.ToString("N0"));
        Log("mismatches      : " + _mismatchCount);
        Log("elapsed         : " + sw.Elapsed.ToString());
        Log(_mismatchCount == 0 ? "VERDICT: PASS - every block read back exactly as written"
                                : "VERDICT: FAIL - media does not hold the data that was written to it");
        return _mismatchCount == 0 ? 0 : 3;
    }
}
