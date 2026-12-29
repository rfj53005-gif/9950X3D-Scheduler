using System;
using System.IO;
using System.ComponentModel;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

// Windows PowerShell 5.1 / .NET Framework, x64. No driver or game hooks.
namespace X3D {
    public sealed class Layout {
        public int CacheClass, FastClass;
        public bool Uniform { get { return CacheClass == 0 && FastClass == 0; } }
        public bool Split { get { return CacheClass == 1 && FastClass == 0; } }
    }

    public static class Cpu {
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetLogicalProcessorInformationEx(int kind, [Out] byte[] data, ref uint size);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetSystemCpuSetInformation([Out] byte[] data, uint size, out uint written, IntPtr process, uint flags);

        static void Check(bool ok) {
            if (!ok) throw new InvalidDataException("Expected one group, 16C/32T, L3 96 MiB on 0-15 and 32 MiB on 16-31, consistent CPU classes.");
        }
        static byte[] Load(int kind) {
            uint n = 0;
            GetLogicalProcessorInformationEx(kind, null, ref n);
            Check(n > 0);
            byte[] data = new byte[n];
            if (!GetLogicalProcessorInformationEx(kind, data, ref n)) throw new Win32Exception();
            Check(n == data.Length);
            return data;
        }
        static int Size(byte[] data, int i, int off, int minimum) {
            Check(data.Length - i >= minimum);
            int n = BitConverter.ToInt32(data, i + off);
            Check(n >= minimum && n <= data.Length - i);
            return n;
        }
        public static Layout Read() {
            Check(Environment.Is64BitProcess && Environment.ProcessorCount == 32);
            byte[] caches = Load(2), cores = Load(0);
            uint n;
            GetSystemCpuSetInformation(null, 0, out n, IntPtr.Zero, 0);
            Check(n > 0);
            byte[] sets = new byte[n];
            if (!GetSystemCpuSetInformation(sets, n, out n, IntPtr.Zero, 0)) throw new Win32Exception();
            Check(n == sets.Length);
            return Decode(caches, cores, sets);
        }
        // Kept separate so a simulated topology can be tested without matching hardware.
        public static Layout Decode(byte[] caches, byte[] cores, byte[] sets) {
            ulong seen = 0;
            for (int i=0,n; i<caches.Length; i+=n) {
                n = Size(caches,i,4,56);
                Check(BitConverter.ToInt32(caches,i) == 2);
                if (caches[i+8] != 3) continue;
                Check(BitConverter.ToUInt16(caches,i+38) <= 1 && BitConverter.ToUInt16(caches,i+48) == 0);
                uint bytes = BitConverter.ToUInt32(caches,i+12);
                ulong mask = BitConverter.ToUInt64(caches,i+40);
                Check((mask == 0xffffUL && bytes == 96*1024*1024) ||
                      (mask == 0xffff0000UL && bytes == 32*1024*1024));
                Check((seen & mask) == 0);
                seen |= mask;
            }
            Check(seen == 0xffffffffUL);
            int[] levels = new int[32];
            seen = 0;
            for (int i=0,n; i<cores.Length; i+=n) {
                n = Size(cores,i,4,48);
                Check(BitConverter.ToInt32(cores,i) == 0 && BitConverter.ToUInt16(cores,i+30) == 1 &&
                      BitConverter.ToUInt16(cores,i+40) == 0);
                ulong mask = BitConverter.ToUInt64(cores,i+32);
                int x = 0;
                while (x<32 && (mask & (1UL << x)) == 0) x++;
                Check(x < 32 && (x % 2) == 0 && mask == (3UL << x) && (seen & mask) == 0);
                levels[x] = levels[x+1] = cores[i+9];
                seen |= mask;
            }
            Check(seen == 0xffffffffUL);
            seen = 0;
            for (int i=0,n; i<sets.Length; i+=n) {
                n = Size(sets,i,0,8);
                if (BitConverter.ToInt32(sets,i+4) != 0) continue;
                Check(n >= 24);
                int x = sets[i+14];
                Check(x < 32 && BitConverter.ToUInt16(sets,i+12) == 0 && (seen & (1UL << x)) == 0);
                Check(sets[i+18] == levels[x] && levels[x] == levels[x<16 ? 0 : 16]);
                seen |= 1UL << x;
            }
            Check(seen == 0xffffffffUL);
            return new Layout { CacheClass=levels[0], FastClass=levels[16] };
        }
    }

    public static class Sets {
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern IntPtr OpenProcess(uint rights, bool inherit, int pid);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool GetExitCodeProcess(IntPtr h, out uint code);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool QueryFullProcessImageName(IntPtr h, uint flags, StringBuilder path, ref int size);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool GetProcessDefaultCpuSetMasks(IntPtr h, [Out] byte[] groups, ushort count, out ushort needed);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool SetProcessDefaultCpuSetMasks(IntPtr h, [In] byte[] groups, ushort count);
        [DllImport("powrprof.dll")]
        static extern uint PowerGetActiveScheme(IntPtr key, out IntPtr result);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);

        public static Guid PowerPlan() {
            IntPtr p;
            uint code = PowerGetActiveScheme(IntPtr.Zero, out p);
            if (code != 0) throw new Win32Exception((int)code);
            try { return (Guid)Marshal.PtrToStructure(p,typeof(Guid)); }
            finally { LocalFree(p); }
        }
        static ulong Read(IntPtr h) {
            ushort n;
            byte[] group = new byte[16]; // GROUP_AFFINITY on x64
            if (!GetProcessDefaultCpuSetMasks(h,group,1,out n)) throw new Win32Exception();
            if (n == 0) return 0;
            if (n != 1 || BitConverter.ToUInt16(group,8) != 0) throw new InvalidDataException("Unexpected CPU group");
            return BitConverter.ToUInt64(group,0);
        }
        static void Set(IntPtr h, ulong mask) {
            byte[] group = null;
            if (mask != 0) {
                group = new byte[16];
                BitConverter.GetBytes(mask).CopyTo(group,0);
            }
            if (!SetProcessDefaultCpuSetMasks(h,group,(ushort)(mask == 0 ? 0 : 1))) throw new Win32Exception();
        }
        public static string Inspect(int pid) {
            IntPtr h = OpenProcess(0x1000,false,pid);
            if (h == IntPtr.Zero) throw new Win32Exception();
            try { return Read(h).ToString("X8"); }
            finally { CloseHandle(h); }
        }

        // Retain the original handle. A later process with the same PID must never be cleared.
        sealed class Entry : IDisposable {
            public IntPtr Handle;
            public ulong Mask;
            public bool Alive {
                get { uint status; return GetExitCodeProcess(Handle,out status) && status == 259; }
            }
            public void Dispose() {
                try {
                    if (Alive && Read(Handle) == Mask) Set(Handle,0);
                } catch (Win32Exception) { }
                catch (InvalidDataException) { }
                finally { CloseHandle(Handle); }
            }
        }
        static Entry Assign(int id, string file, ulong target) {
            IntPtr h = OpenProcess(0x3000,false,id); // QUERY_LIMITED_INFORMATION | SET_LIMITED_INFORMATION
            if (h == IntPtr.Zero) return null;
            try {
                var path = new StringBuilder(32768);
                int length = path.Capacity;
                if (!QueryFullProcessImageName(h,0,path,ref length) ||
                    !String.Equals(Path.GetFileName(path.ToString()),file,StringComparison.OrdinalIgnoreCase)) return null;
                if (Read(h) != 0) return null;
                Set(h,target);
                var entry = new Entry { Handle=h, Mask=target };
                h = IntPtr.Zero;
                return entry;
            } finally { if (h != IntPtr.Zero) CloseHandle(h); }
        }

        static void Sweep(Dictionary<string,ulong> rules, Dictionary<int,Entry> owned, int session) {
            foreach (int id in new List<int>(owned.Keys)) {
                if (!owned[id].Alive) { owned[id].Dispose(); owned.Remove(id); }
            }
            foreach (Process p in Process.GetProcesses()) {
                using (p) {
                    try {
                        ulong mask;
                        string name = p.ProcessName + ".exe";
                        if (!rules.TryGetValue(name,out mask) || owned.ContainsKey(p.Id) || p.SessionId != session) continue;
                        Entry e = Assign(p.Id,name,mask);
                        if (e != null) owned.Add(p.Id,e);
                    } catch (Win32Exception) { } // Exited or access denied. Never force access.
                    catch (InvalidOperationException) { }
                    catch (InvalidDataException) { }
                }
            }
        }
        public static void Watch(string folder, Guid plan, string[] games, string[] background) {
            var rules = new Dictionary<string,ulong>(StringComparer.OrdinalIgnoreCase);
            foreach (string name in games) rules.Add(name,0x0000ffffUL);
            foreach (string name in background) rules.Add(name,0xffff0000UL);
            int session;
            using (Process self = Process.GetCurrentProcess()) session = self.SessionId;
            var owned = new Dictionary<int,Entry>();
            string stop = Path.Combine(folder,"stop.flag");
            string ready = Path.Combine(folder,"ready.flag");
            bool started = false;
            try {
                while (!File.Exists(stop) && PowerPlan() == plan) {
                    Sweep(rules,owned,session);
                    if (!started) { File.WriteAllText(ready,"ready"); started = true; }
                    for (int tick=0; tick<8 && !File.Exists(stop); tick++) Thread.Sleep(250);
                }
            } finally {
                foreach (Entry e in owned.Values) e.Dispose();
                File.Delete(ready);
            }
        }
    }
}
