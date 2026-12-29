// LodTweak - minimal NVAPI DRS (driver profile) wrapper
// Setting IDs / struct layouts per NVIDIA NvApiDriverSettings.h and nvidiaProfileInspector.
// C# 5 syntax only (compiled by Windows PowerShell 5.1 Add-Type).
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace LodTweak
{
    [StructLayout(LayoutKind.Sequential, Pack = 8, CharSet = CharSet.Unicode)]
    public struct NVDRS_SETTING
    {
        public uint version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)]
        public string settingName;
        public uint settingId;
        public int settingType;
        public int settingLocation;
        public uint isCurrentPredefined;
        public uint isPredefinedValid;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 4100)]
        public byte[] predefinedValue;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 4100)]
        public byte[] currentValue;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 8, CharSet = CharSet.Unicode)]
    public struct NVDRS_PROFILE
    {
        public uint version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)]
        public string profileName;
        public uint gpuSupport;
        public uint isPredefined;
        public uint numOfApps;
        public uint numOfSettings;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 8, CharSet = CharSet.Unicode)]
    public struct NVDRS_APPLICATION_V4
    {
        public uint version;
        public uint isPredefined;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)]
        public string appName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)]
        public string userFriendlyName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)]
        public string launcher;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)]
        public string fileInFolder;
        public uint bitvector1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)]
        public string commandLine;
    }

    public class SettingState
    {
        public bool Found;          // the driver knows a value (this profile, base or global); false = driver default
        public bool InProfile;      // setting stored in this profile (not inherited from global/base)
        public bool UserModified;   // value set by user (not NVIDIA predefined)
        public uint Value;          // effective value
    }

    public static class NvDrs
    {
        // Setting IDs
        public const uint AA_MODE_REPLAY_ID = 0x10D48A85;      // Antialiasing - Transparency Supersampling
        public const uint LODBIASADJUST_ID = 0x00738E8F;       // Texture filtering - LOD Bias (DX)
        public const uint AUTO_LODBIASADJUST_ID = 0x00638E8F;  // Texture filtering - Driver Controlled LOD Bias

        // Values
        public const uint REPLAY_OFF = 0x00000000;
        public const uint REPLAY_MODE_ALL = 0x00000008;        // AA_MODE_REPLAY_MODE_ALL
        public const uint REPLAY_SGSSAA_2X = 0x00000018;       // 2x Sparse Grid Supersampling

        const int NVAPI_OK = 0;
        const int NVAPI_SETTING_NOT_FOUND = -160;
        const int NVAPI_PROFILE_NOT_FOUND = -163;
        const int NVAPI_EXECUTABLE_NOT_FOUND = -166;
        const int NVAPI_EXECUTABLE_ALREADY_IN_USE = -167;

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] static extern IntPtr LoadLibraryA(string name);
        [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr h, string name);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate IntPtr QueryInterfaceD(uint id);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int InitializeD();
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int CreateSessionD(ref IntPtr s);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int SessionD(IntPtr s);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FindProfileByNameD(IntPtr s, [MarshalAs(UnmanagedType.LPWStr)] string name, ref IntPtr p);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int CreateProfileD(IntPtr s, ref NVDRS_PROFILE info, ref IntPtr p);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int DeleteProfileD(IntPtr s, IntPtr p);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int GetProfileInfoD(IntPtr s, IntPtr p, ref NVDRS_PROFILE info);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FindAppD(IntPtr s, [MarshalAs(UnmanagedType.LPWStr)] string app, ref IntPtr p, ref NVDRS_APPLICATION_V4 a);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int CreateAppD(IntPtr s, IntPtr p, ref NVDRS_APPLICATION_V4 a);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int SetSettingD(IntPtr s, IntPtr p, ref NVDRS_SETTING st, uint x, uint y);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int GetSettingD(IntPtr s, IntPtr p, uint id, ref NVDRS_SETTING st, ref uint x);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int ProfileSettingD(IntPtr s, IntPtr p, uint id);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int DriverVersionD(ref uint ver, StringBuilder branch);

        static QueryInterfaceD qi;
        static IntPtr session = IntPtr.Zero;

        static T Fn<T>(uint id, uint fallback) where T : class
        {
            IntPtr p = qi(id);
            if (p == IntPtr.Zero && fallback != 0) p = qi(fallback);
            if (p == IntPtr.Zero) throw new Exception(string.Format("NVAPI function 0x{0:X8} is not available", id));
            return Marshal.GetDelegateForFunctionPointer(p, typeof(T)) as T;
        }
        static T Fn<T>(uint id) where T : class { return Fn<T>(id, 0); }

        static uint Ver<T>(int v) { return (uint)(Marshal.SizeOf(typeof(T)) | (v << 16)); }
        public static uint SettingVersion { get { return Ver<NVDRS_SETTING>(1); } }
        public static uint ProfileVersion { get { return Ver<NVDRS_PROFILE>(1); } }
        public static uint AppVersion { get { return Ver<NVDRS_APPLICATION_V4>(4); } }

        static string StatusName(int st)
        {
            switch (st)
            {
                case -1: return "NVAPI_ERROR";
                case -3: return "NVAPI_NO_IMPLEMENTATION";
                case -5: return "NVAPI_INVALID_ARGUMENT";
                case -6: return "NVAPI_NVIDIA_DEVICE_NOT_FOUND";
                case -9: return "NVAPI_INCOMPATIBLE_STRUCT_VERSION";
                case -137: return "NVAPI_INVALID_USER_PRIVILEGE (run as administrator)";
                case -160: return "NVAPI_SETTING_NOT_FOUND";
                case -163: return "NVAPI_PROFILE_NOT_FOUND";
                case -164: return "NVAPI_PROFILE_NAME_IN_USE";
                case -166: return "NVAPI_EXECUTABLE_NOT_FOUND";
                case -167: return "NVAPI_EXECUTABLE_ALREADY_IN_USE";
                case -175: return "NVAPI_ACCESS_DENIED (run as administrator)";
                default: return "NVAPI status " + st;
            }
        }
        static void Check(int st, string what)
        {
            if (st != NVAPI_OK) throw new Exception(what + ": " + StatusName(st));
        }

        static NVDRS_SETTING NewSetting()
        {
            NVDRS_SETTING s = new NVDRS_SETTING();
            s.version = SettingVersion;
            s.settingName = "";
            s.predefinedValue = new byte[4100];
            s.currentValue = new byte[4100];
            return s;
        }
        static NVDRS_APPLICATION_V4 NewApp()
        {
            NVDRS_APPLICATION_V4 a = new NVDRS_APPLICATION_V4();
            a.version = AppVersion;
            a.appName = ""; a.userFriendlyName = ""; a.launcher = ""; a.fileInFolder = ""; a.commandLine = "";
            return a;
        }

        public static void Open()
        {
            if (session != IntPtr.Zero) return;
            if (IntPtr.Size != 8) throw new Exception("64-bit PowerShell is required.");
            IntPtr lib = LoadLibraryA("nvapi64.dll");
            if (lib == IntPtr.Zero) throw new Exception("nvapi64.dll not found - is the NVIDIA driver installed?");
            IntPtr q = GetProcAddress(lib, "nvapi_QueryInterface");
            if (q == IntPtr.Zero) throw new Exception("nvapi_QueryInterface not found.");
            qi = (QueryInterfaceD)Marshal.GetDelegateForFunctionPointer(q, typeof(QueryInterfaceD));
            Check(Fn<InitializeD>(0x0150E828)(), "NvAPI_Initialize");
            IntPtr s = IntPtr.Zero;
            Check(Fn<CreateSessionD>(0x0694D52E)(ref s), "DRS_CreateSession");
            int load = Fn<SessionD>(0x375DBD6B)(s);
            if (load != NVAPI_OK) Fn<SessionD>(0xDAD9CFF8)(s);   // do not leak the session
            Check(load, "DRS_LoadSettings");
            session = s;
        }

        public static void Save()
        {
            Check(Fn<SessionD>(0xFCBC7E14)(session), "DRS_SaveSettings");
        }

        public static void Close()
        {
            if (session == IntPtr.Zero) return;
            Fn<SessionD>(0xDAD9CFF8)(session);
            session = IntPtr.Zero;
        }

        public static string DriverVersion()
        {
            try
            {
                uint v = 0; StringBuilder b = new StringBuilder(64);
                if (Fn<DriverVersionD>(0x2926AAAD)(ref v, b) == NVAPI_OK)
                    return string.Format("{0}.{1:00}", v / 100, v % 100);
            }
            catch { }
            return "?";
        }

        static IntPtr FindProfile(string name)
        {
            IntPtr p = IntPtr.Zero;
            int st = Fn<FindProfileByNameD>(0x7E4A9A0B)(session, name, ref p);
            if (st == NVAPI_PROFILE_NOT_FOUND) return IntPtr.Zero;
            Check(st, "DRS_FindProfileByName '" + name + "'");
            return p;
        }
        static IntPtr ProfileOrThrow(string name)
        {
            IntPtr p = FindProfile(name);
            if (p == IntPtr.Zero) throw new Exception("Profile '" + name + "' does not exist.");
            return p;
        }
        static string ProfileName(IntPtr p)
        {
            NVDRS_PROFILE info = new NVDRS_PROFILE();
            info.version = ProfileVersion; info.profileName = "";
            Check(Fn<GetProfileInfoD>(0x61CD6FD6)(session, p, ref info), "DRS_GetProfileInfo");
            return info.profileName;
        }

        public static bool ProfileExists(string name) { return FindProfile(name) != IntPtr.Zero; }

        /// Returns the name of the profile that already owns exePath, or "" if none.
        public static string ProfileForExe(string exePath)
        {
            IntPtr p = IntPtr.Zero;
            NVDRS_APPLICATION_V4 a = NewApp();
            int st = Fn<FindAppD>(0xEEE566B2)(session, exePath, ref p, ref a);
            if (st == NVAPI_EXECUTABLE_NOT_FOUND) return "";
            Check(st, "DRS_FindApplicationByName '" + exePath + "'");
            return ProfileName(p);
        }

        /// Creates (if needed) a custom profile and attaches the exe name to it.
        public static void AttachExe(string profileName, string exeName)
        {
            IntPtr p = FindProfile(profileName);
            if (p == IntPtr.Zero)
            {
                NVDRS_PROFILE info = new NVDRS_PROFILE();
                info.version = ProfileVersion;
                info.profileName = profileName;
                Check(Fn<CreateProfileD>(0xCC176068)(session, ref info, ref p), "DRS_CreateProfile");
            }
            NVDRS_APPLICATION_V4 a = NewApp();
            a.appName = exeName;
            a.userFriendlyName = exeName;
            int st = Fn<CreateAppD>(0x4347A9DE)(session, p, ref a);
            if (st == NVAPI_EXECUTABLE_ALREADY_IN_USE) return;
            Check(st, "DRS_CreateApplication '" + exeName + "'");
        }

        public static SettingState GetState(string profileName, uint id)
        {
            IntPtr p = ProfileOrThrow(profileName);
            NVDRS_SETTING s = NewSetting();
            uint x = 0;
            int st = Fn<GetSettingD>(0xEA99498D, 0x73BF8338)(session, p, id, ref s, ref x);
            SettingState r = new SettingState();
            if (st == NVAPI_SETTING_NOT_FOUND) return r;
            Check(st, string.Format("DRS_GetSetting 0x{0:X8}", id));
            r.Found = true;
            r.Value = BitConverter.ToUInt32(s.currentValue, 0);
            r.InProfile = s.settingLocation == 0;               // NVDRS_CURRENT_PROFILE_LOCATION
            r.UserModified = r.InProfile && s.isCurrentPredefined == 0;
            return r;
        }

        public static void SetDword(string profileName, uint id, uint value)
        {
            IntPtr p = ProfileOrThrow(profileName);
            NVDRS_SETTING s = NewSetting();
            s.settingId = id;
            s.settingType = 0; // NVDRS_DWORD_TYPE
            byte[] b = BitConverter.GetBytes(value);
            Buffer.BlockCopy(b, 0, s.currentValue, 0, 4);
            Check(Fn<SetSettingD>(0x8A2CF5F5, 0x577DD202)(session, p, ref s, 0, 0), string.Format("DRS_SetSetting 0x{0:X8}", id));
        }

        /// Puts a setting back to the state captured by GetState.
        public static void RestoreState(string profileName, uint id, bool inProfile, bool userModified, uint value)
        {
            IntPtr p = FindProfile(profileName);
            if (p == IntPtr.Zero) return;
            if (userModified) { SetDword(profileName, id, value); return; }
            if (inProfile)
            {   // NVIDIA predefined value -> restore driver default for this profile
                int st = Fn<ProfileSettingD>(0x7DD5B261, 0x53F0381E)(session, p, id);
                if (st != NVAPI_SETTING_NOT_FOUND) Check(st, string.Format("DRS_RestoreProfileDefaultSetting 0x{0:X8}", id));
                return;
            }
            int d = Fn<ProfileSettingD>(0xD20D29DF, 0xE4A26362)(session, p, id);
            if (d != NVAPI_SETTING_NOT_FOUND) Check(d, string.Format("DRS_DeleteProfileSetting 0x{0:X8}", id));
        }

        public static void DeleteProfile(string profileName)
        {
            IntPtr p = FindProfile(profileName);
            if (p == IntPtr.Zero) return;
            Check(Fn<DeleteProfileD>(0x17093206)(session, p), "DRS_DeleteProfile '" + profileName + "'");
        }
    }

    /// Small Win32 helpers for the GUI (dark title bar, hiding the console window).
    public static class Win32
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
        [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
        [DllImport("kernel32.dll")] static extern uint GetConsoleProcessList(uint[] list, uint count);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int cmd);

        public static void UseDarkTitleBar(IntPtr hwnd, int captionColorRef)
        {
            int on = 1;
            if (DwmSetWindowAttribute(hwnd, 20, ref on, 4) != 0)   // DWMWA_USE_IMMERSIVE_DARK_MODE
                DwmSetWindowAttribute(hwnd, 19, ref on, 4);        // pre-20H1 value
            DwmSetWindowAttribute(hwnd, 35, ref captionColorRef, 4); // DWMWA_CAPTION_COLOR (Windows 11)
        }

        /// Hides the console window, but only if no other process (e.g. a user's terminal) shares it.
        public static void HideOwnConsole()
        {
            IntPtr c = GetConsoleWindow();
            if (c == IntPtr.Zero) return;
            uint[] list = new uint[8];
            if (GetConsoleProcessList(list, 8) <= 1) ShowWindow(c, 0);
        }
    }
}