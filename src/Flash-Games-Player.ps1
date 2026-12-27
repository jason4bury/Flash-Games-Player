<#
.SYNOPSIS
    Flash Games Player - Your old Flash games in one tidy library, played with Ruffle.

.DESCRIPTION
    Keeps a library of Flash games (.swf files) from the folders and files you add: pictures, types,
    favourites, play counts and what you played last. Play starts the game in Ruffle, the free Flash
    Player emulator (https://ruffle.rs). If Ruffle isn't on the PC, the app can get the newest Windows
    build from Ruffle's GitHub releases, or use a ruffle.exe you already have. No games are included.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Flash Games Player v<version>\" release folders, their zips and
                                        "Flash Games Player.lnk", made by Build.cmd (no exe)
    Settings, library and pictures: %APPDATA%\Flash Games Player
    Ruffle (when the app gets it):  %LOCALAPPDATA%\Flash Games Player\Ruffle

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
    Test switches (environment): FGP_DATA_DIR, FGP_LOCAL_DIR, FGP_RUFFLE_API, FGP_LOOK, FGP_TEST_HOOK.
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Flash Games Player v<version>".
$script:AppName     = 'Flash Games Player'
$script:AppVersion  = '1.04'
$script:Description = 'PowerShell/WPF tool for keeping a library of Flash games and playing them with Ruffle'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Flash-Games-Player'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Flash-Games-Player'   # taskbar ID; the shortcut made by New-FlashGamesPlayerShortcut.ps1 uses the same one
$script:FlashpointUrl = 'https://flashpointarchive.org'   # where to find old Flash games (a link only; nothing is downloaded from it)
$script:RuffleApi   = if ($env:FGP_RUFFLE_API) { $env:FGP_RUFFLE_API } else { 'https://api.github.com/repos/ruffle-rs/ruffle' }

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only:
# the tiles, buttons and (with tools\Make-Icon.ps1) the icon all follow it.
# Lime is bright, so white text sits on a deeper lime in the light look and dark ink on a lighter lime in the dark look.
$script:AccentColour = '#5E9A1E'   # Lime (chosen at build time; no colour setting in the app)
$script:FillColour   = '#4A7D14'   # behind white text in the light look: 5.0:1
$script:LightAccent  = '#467A12'   # headings, links and focus lines in the light look (on white: 5.2:1)
$script:DarkFill     = '#7CC134'   # behind dark ink in the dark look: 8:1
$script:DarkAccent   = '#9BD45A'   # headings, links and focus lines in the dark look

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Flash Games Player v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# %APPDATA%\<App Name>: never inside Source\ (keeps personal data out of git) or a release folder
       (each version has its own). FGP_DATA_DIR overrides it (for tests). #>
    if ($env:FGP_DATA_DIR) { return $env:FGP_DATA_DIR }
    return (Join-Path $env:APPDATA $script:AppName)
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LibraryPath  = Join-Path $script:DataDir 'library.json'
$script:PicturesDir  = Join-Path $script:DataDir 'pictures'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
# Ruffle is a program, so it goes in Local AppData (not the roaming folder). FGP_LOCAL_DIR overrides it (for tests).
$script:LocalDir     = if ($env:FGP_LOCAL_DIR) { $env:FGP_LOCAL_DIR } else { Join-Path $env:LOCALAPPDATA $script:AppName }
$script:OwnRuffleDir = Join-Path $script:LocalDir 'Ruffle'
foreach ($d in $script:DataDir, $script:PicturesDir) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.IO.Compression.FileSystem

# Folder picker: when this tool needs the user to choose a folder, use
#   $dlg = New-Object HomeTools.FolderDialog; $dlg.Description = '...'; if ($dlg.ShowDialog() -eq 'OK') { $dlg.SelectedPath }
# (Windows' own Explorer-style box), never System.Windows.Forms.FolderBrowserDialog.
# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


#region CORE
# ---------------------------------------------------------------------------
#  C# core: a game in the library (so the tiles update themselves), reading a
#  .swf file's header, and downloading in the background (so the window never freezes).
# ---------------------------------------------------------------------------
if (-not ('FlashGames.Game' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Text;
using System.Threading;
using System.Net.Sockets;
namespace FlashGames {
    public class Game : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        private void Changed(string p) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) { h(this, new PropertyChangedEventArgs(p)); } }
        private string name = "", type = "Other", picture = "";
        private bool favourite, missing;
        private int plays;
        private DateTime lastPlayed = DateTime.MinValue;
        private object image;
        public string Id { get; set; }
        public string Path { get; set; }
        public string Folder { get; set; }          // the games folder it was found in; "" when added as a file
        public DateTime Added { get; set; }
        public long Size { get; set; }
        public string Name { get { return name; } set { name = value ?? ""; Changed("Name"); } }
        public string Type { get { return type; } set { type = string.IsNullOrEmpty(value) ? "Other" : value; Changed("Type"); } }
        public string Picture { get { return picture; } set { picture = value ?? ""; Changed("Picture"); } }   // its own picture, in the pictures folder
        public bool Favourite { get { return favourite; } set { favourite = value; Changed("Favourite"); } }
        public bool Missing { get { return missing; } set { missing = value; Changed("Missing"); } }
        public int Plays { get { return plays; } set { plays = value; Changed("Plays"); Changed("PlaysText"); } }
        public DateTime LastPlayed { get { return lastPlayed; } set { lastPlayed = value; Changed("LastPlayed"); Changed("LastPlayedText"); } }
        public object Image { get { return image; } set { image = value; Changed("Image"); Changed("HasImage"); } }
        public bool HasImage { get { return image != null; } }
        public string PlaysText { get { return plays == 0 ? "Not played yet" : (plays == 1 ? "Played once" : "Played " + plays + " times"); } }
        public string LastPlayedText { get { return lastPlayed == DateTime.MinValue ? "Never" : lastPlayed.ToString("d MMM yyyy, HH:mm"); } }
        public string FileName { get { return System.IO.Path.GetFileName(Path ?? ""); } }
        // From the Flashpoint Archive (empty for your own files).
        public string Developer { get; set; }
        public string Year { get; set; }
        public string Description { get; set; }
        public string FlashpointId { get; set; }
        public string LaunchUrl { get; set; }       // the game's old web address: it's played from there (see GameServer)
    }

    // A game found in a Flashpoint Archive search.
    public class FpResult : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        private void Changed(string p) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) { h(this, new PropertyChangedEventArgs(p)); } }
        private bool ticked, have;
        private string status = "";
        public string Id { get; set; }
        public string Title { get; set; }
        public string Developer { get; set; }
        public string Tags { get; set; }
        public string Logo { get; set; }
        public bool Ticked { get { return ticked; } set { ticked = value; Changed("Ticked"); } }
        public bool Have { get { return have; } set { have = value; Changed("Have"); Changed("CanTick"); } }
        public bool CanTick { get { return !have; } }
        public string Status { get { return status; } set { status = value ?? ""; Changed("Status"); } }
    }

    public static class Swf {
        // Does the file start like a Flash movie (FWS, CWS or ZWS)?
        public static bool IsFlash(string path) {
            try {
                using (FileStream fs = File.OpenRead(path)) {
                    byte[] h = new byte[3];
                    if (fs.Read(h, 0, 3) < 3) { return false; }
                    string sig = Encoding.ASCII.GetString(h, 0, 3);
                    return sig == "FWS" || sig == "CWS" || sig == "ZWS";
                }
            } catch (Exception) { return false; /* can't be opened: not counted as a Flash game */ }
        }
        // "Flash 9 - 550 x 400 - 24 frames a second", "" if it can't be read, or "Not a Flash file".
        public static string Describe(string path) {
            try {
                using (FileStream fs = File.OpenRead(path)) {
                    byte[] h = new byte[8];
                    if (fs.Read(h, 0, 8) < 8) { return "Not a Flash file"; }
                    string sig = Encoding.ASCII.GetString(h, 0, 3);
                    int ver = h[3];
                    Stream body;
                    if (sig == "FWS") { body = fs; }
                    else if (sig == "CWS") { fs.ReadByte(); fs.ReadByte(); body = new DeflateStream(fs, CompressionMode.Decompress); }
                    else if (sig == "ZWS") { return "Flash " + ver + " (LZMA-packed)"; }
                    else { return "Not a Flash file"; }
                    byte[] b = new byte[40];
                    int n = 0;
                    while (n < b.Length) { int r = body.Read(b, n, b.Length - n); if (r <= 0) { break; } n += r; }
                    int nbits = b[0] >> 3;
                    int bit = 5;
                    int[] v = new int[4];
                    for (int i = 0; i < 4; i++) {
                        int x = 0;
                        for (int k = 0; k < nbits; k++) { int by = b[bit / 8]; x = (x << 1) | ((by >> (7 - bit % 8)) & 1); bit++; }
                        if (nbits > 0 && ((x >> (nbits - 1)) & 1) == 1) { x -= (1 << nbits); }
                        v[i] = x;
                    }
                    int used = (bit + 7) / 8;
                    double fps = b[used + 1] + b[used] / 256.0;
                    int w = (v[1] - v[0]) / 20, ht = (v[3] - v[2]) / 20;
                    string s = "Flash " + ver;
                    if (w > 0 && ht > 0 && w < 20000 && ht < 20000) { s += " · " + w + " x " + ht; }
                    if (fps > 0 && fps < 200) { s += " · " + Math.Round(fps, 1) + " frames a second"; }
                    return s;
                }
            } catch (Exception) { return ""; /* an odd header: no details shown */ }
        }
    }

    // A tiny web proxy on this PC, only for Ruffle, while a Flashpoint Archive game plays. The game is
    // started from its old web address and asks for its files there; they come from its own folder, or,
    // the first time, from the archive's copy of the old site (and are kept in the folder for next time).
    // This is how the Flashpoint launcher plays games too: their own checks see the address they expect.
    public class GameServer {
        private static readonly object DownloadLock = new object();
        private static readonly object LogLock = new object();
        private TcpListener listener;
        private string root, archive, logPath;
        public int Port;
        public int Served, Downloaded, Missing;
        public static GameServer Start(string root, string archive, string logPath) {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            GameServer g = new GameServer();
            g.root = System.IO.Path.GetFullPath(root).TrimEnd('\\') + "\\";
            g.archive = (archive ?? "").TrimEnd('/');
            g.logPath = logPath;
            g.listener = new TcpListener(IPAddress.Loopback, 0);
            g.listener.Start();
            g.Port = ((IPEndPoint)g.listener.LocalEndpoint).Port;
            Thread th = new Thread(g.Loop);
            th.IsBackground = true;
            th.Start();
            return g;
        }
        public void Stop() { try { listener.Stop(); } catch (Exception) { /* already stopped */ } }
        private void Log(string text) {
            if (string.IsNullOrEmpty(logPath)) { return; }
            lock (LogLock) { try { File.AppendAllText(logPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + text + Environment.NewLine); } catch (Exception) { /* the log itself can't be written: nothing more to do */ } }
        }
        private void Loop() {
            while (true) {
                TcpClient c;
                try { c = listener.AcceptTcpClient(); } catch (Exception) { return; /* the server was stopped */ }
                ThreadPool.QueueUserWorkItem(Handle, c);
            }
        }
        private static void Send(Stream s, string status, byte[] body, bool head) {
            string h = "HTTP/1.1 " + status + "\r\nContent-Length: " + (body == null ? 0 : body.Length) + "\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n";
            byte[] hb = Encoding.ASCII.GetBytes(h);
            s.Write(hb, 0, hb.Length);
            if (body != null && !head) { s.Write(body, 0, body.Length); }
        }
        private void Handle(object o) {
            TcpClient c = (TcpClient)o;
            try {
                using (c) {
                    NetworkStream s = c.GetStream();
                    s.ReadTimeout = 15000;
                    MemoryStream m = new MemoryStream();
                    int last4 = 0, b;
                    while (m.Length < 65536 && (b = s.ReadByte()) >= 0) {
                        m.WriteByte((byte)b);
                        last4 = (last4 << 8) | b;
                        if (last4 == 0x0D0A0D0A) { break; }
                    }
                    string head = Encoding.ASCII.GetString(m.ToArray());
                    string[] first = head.Split(new[] { "\r\n" }, StringSplitOptions.None)[0].Split(' ');
                    if (first.Length < 2) { Send(s, "400 Bad Request", null, false); return; }
                    string method = first[0].ToUpperInvariant();
                    if (method == "CONNECT") { Send(s, "502 Bad Gateway", null, false); Log("Game asked for a secure (https) address, which can't be served: " + first[1]); return; }
                    Uri u;
                    if (!Uri.TryCreate(first[1], UriKind.Absolute, out u) || (u.Scheme != "http" && u.Scheme != "https")) { Send(s, "400 Bad Request", null, false); return; }
                    string rel = u.Host + Uri.UnescapeDataString(u.AbsolutePath).Replace('/', '\\');
                    if (rel.EndsWith("\\")) { rel += "index.html"; }
                    string full = System.IO.Path.GetFullPath(System.IO.Path.Combine(root, rel));
                    if (!full.StartsWith(root, StringComparison.OrdinalIgnoreCase)) { Send(s, "403 Forbidden", null, false); return; }
                    if (!File.Exists(full) && archive.Length > 0) { GetFromArchive(u, full); }
                    if (File.Exists(full)) {
                        Send(s, "200 OK", File.ReadAllBytes(full), method == "HEAD");
                        Interlocked.Increment(ref Served);
                    } else {
                        Send(s, "404 Not Found", null, method == "HEAD");
                        Interlocked.Increment(ref Missing);
                        Log("Game file not in the archive: " + u.GetLeftPart(UriPartial.Path));
                    }
                }
            } catch (Exception e) { Log("Game file server: " + e.Message); }
        }
        private void GetFromArchive(Uri u, string full) {
            lock (DownloadLock) {
                if (File.Exists(full)) { return; }
                string url = archive + "/" + u.Host + u.AbsolutePath;
                string part = full + ".part";
                try {
                    HttpWebRequest r = (HttpWebRequest)WebRequest.Create(url);
                    r.UserAgent = "Flash-Games-Player";
                    r.Timeout = 60000;
                    r.ReadWriteTimeout = 60000;
                    using (HttpWebResponse resp = (HttpWebResponse)r.GetResponse())
                    using (Stream rs = resp.GetResponseStream()) {
                        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(full));
                        using (FileStream fs = File.Create(part)) { rs.CopyTo(fs); }
                    }
                    File.Move(part, full);
                    Interlocked.Increment(ref Downloaded);
                    Log("Got game file from the archive: " + u.GetLeftPart(UriPartial.Path));
                } catch (Exception e) { Log("Couldn't get game file from the archive: " + u.GetLeftPart(UriPartial.Path) + " (" + e.Message + ")");
                    try { if (File.Exists(part)) { File.Delete(part); } } catch (Exception) { /* best effort: a part file left behind is replaced next time */ }
                }
            }
        }
    }

    // Downloads a web page (to Text) or a file (to Path) on a pool thread; the window polls State.
    public class Fetch {
        public volatile int State;    // 0 waiting, 1 running, 2 done, 3 failed, 4 cancelled
        public long Got, Total;
        public string Error = "", Text = "";
        private volatile bool cancel;
        public void Cancel() { cancel = true; }
        public void Start(string url, string path) {
            State = 1;
            ThreadPool.QueueUserWorkItem(delegate { Run(url, path); });
        }
        private void Run(string url, string path) {
            try {
                ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.UserAgent = "Flash-Games-Player";
                req.Timeout = 30000; req.ReadWriteTimeout = 60000; req.AllowAutoRedirect = true;
                if (url.Contains("api.github.com")) { req.Accept = "application/vnd.github+json"; }
                using (HttpWebResponse res = (HttpWebResponse)req.GetResponse()) {
                    Total = res.ContentLength;
                    using (Stream s = res.GetResponseStream()) {
                        Stream outS = string.IsNullOrEmpty(path) ? (Stream)new MemoryStream() : File.Create(path);
                        using (outS) {
                            byte[] buf = new byte[65536];
                            int r;
                            while ((r = s.Read(buf, 0, buf.Length)) > 0) {
                                if (cancel) { State = 4; return; }
                                outS.Write(buf, 0, r);
                                Got += r;
                            }
                            if (string.IsNullOrEmpty(path)) { Text = Encoding.UTF8.GetString(((MemoryStream)outS).ToArray()); }
                        }
                    }
                }
                State = 2;
            } catch (WebException e) {
                HttpWebResponse r = e.Response as HttpWebResponse;
                Error = r != null ? ("the server answered " + (int)r.StatusCode + " " + r.StatusDescription) : e.Message;
                State = 3;
            } catch (Exception e) { Error = e.Message; State = 3; }
        }
    }
}
'@
}
#endregion CORE

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Dot = [string][char]0x00B7
$script:Types = @('Arcade', 'Puzzle', 'Platform', 'Shoot-em-up', 'Racing', 'Sports', 'Strategy', 'Adventure', 'Cards and board', 'Other')
$script:PictureExts = @('.png', '.jpg', '.jpeg', '.gif', '.bmp')

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function ConvertTo-Image([byte[]]$Bytes, [int]$Width = 0) {
    <# Picture bytes as a frozen WPF image (or $null if they aren't a picture). #>
    if (-not $Bytes -or $Bytes.Length -lt 8) { return $null }
    try {
        $img = New-Object Windows.Media.Imaging.BitmapImage
        $img.BeginInit()
        $img.StreamSource = New-Object IO.MemoryStream (, $Bytes)
        $img.CacheOption = 'OnLoad'
        if ($Width -gt 0) { $img.DecodePixelWidth = $Width }
        $img.EndInit(); $img.Freeze()
        return $img
    } catch { return $null }   # a picture that can't be read: none shown
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    return (ConvertTo-Image ([IO.File]::ReadAllBytes($path)))
}

function Format-Size([long]$Bytes) {
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return "$Bytes bytes"
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look       = 'System'   # Light, Dark or System (the same as Windows)
        Folders    = @()        # games folders: every .swf in them (and the folders inside) is in the library
        RufflePath = ''         # a ruffle.exe chosen in Settings; empty = look for it
        Fullscreen = $false     # Ruffle options, passed only when this Ruffle has them
        NoMenu     = $false
        Scale      = ''         # '' (the game's own), show-all, exact-fit, no-border, no-scale
        Quality    = ''         # '' (the game's own), low, medium, high, best
        Volume     = 100        # 0-100
        ImportDir  = ''       # where games from the Flashpoint Archive go; empty = Documents\Flash Games
        Tab        = 'All'
        Sort       = 'Name'
        Window     = ''         # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                switch ($p.Name) {
                    'Folders' { $s.Folders = @(@($p.Value) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                    { $_ -in 'Fullscreen', 'NoMenu' } { $s[$p.Name] = [bool]$p.Value }
                    'Volume' { try { $s.Volume = [Math]::Max(0, [Math]::Min(100, [int]$p.Value)) } catch { Write-Verbose 'bad number' } }
                    default { $s[$p.Name] = [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try {
        $o = [pscustomobject]$script:Settings
        $o.Folders = @($script:Settings.Folders)
        ConvertTo-Json -InputObject $o -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  The library: library.json holds every game, and the files taken out of it
#  (so a rescan doesn't put them back). It starts empty: the app never picks a folder by itself.
# ---------------------------------------------------------------------------
$script:Games   = New-Object Collections.ObjectModel.ObservableCollection[FlashGames.Game]
$script:Removed = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)

function Import-Library {
    if (-not (Test-Path -LiteralPath $script:LibraryPath)) { return }
    try {
        $j = Get-Content -LiteralPath $script:LibraryPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($r in @($j.Removed)) { if ($r) { [void]$script:Removed.Add([string]$r) } }
        foreach ($g in @($j.Games)) {
            if (-not $g -or -not $g.Path) { continue }
            $o = New-Object FlashGames.Game
            $o.Id = if ($g.Id) { [string]$g.Id } else { [guid]::NewGuid().ToString('N') }
            $o.Path = [string]$g.Path
            $o.Folder = [string]$g.Folder
            $o.Name = [string]$g.Name
            $o.Type = [string]$g.Type
            $o.Picture = [string]$g.Picture
            $o.Favourite = [bool]$g.Favourite
            $o.Plays = [int]$g.Plays
            $o.Size = [long]$g.Size
            $o.LastPlayed = ConvertTo-Date $g.LastPlayed
            $o.Added = ConvertTo-Date $g.Added
            foreach ($k in 'Developer', 'Year', 'Description', 'FlashpointId', 'LaunchUrl') { $o.$k = [string]$g.$k }
            [void]$script:Games.Add($o)
        }
    } catch {
        Write-AppLog "library.json couldn't be read: $($_.Exception.Message)"
        $script:StartWarning = "Your library (library.json) couldn't be read, so it's empty for now. The file is left as it is until you add a game."
    }
}

function ConvertTo-Date($Value) {
    if (-not $Value) { return [datetime]::MinValue }
    try { return [datetime]::ParseExact([string]$Value, 's', [Globalization.CultureInfo]::InvariantCulture) } catch { return [datetime]::MinValue }   # not a saved date: treated as never
}

function Save-Library {
    try {
        $iso = { param($d) if ($d -eq [datetime]::MinValue) { '' } else { $d.ToString('s') } }
        $out = [pscustomobject]@{
            Games   = @($script:Games | ForEach-Object {
                    [pscustomobject]@{ Id = $_.Id; Path = $_.Path; Folder = $_.Folder; Name = $_.Name; Type = $_.Type; Picture = $_.Picture
                        Favourite = $_.Favourite; Plays = $_.Plays; LastPlayed = (& $iso $_.LastPlayed); Added = (& $iso $_.Added); Size = $_.Size
                        Developer = $_.Developer; Year = $_.Year; Description = $_.Description; FlashpointId = $_.FlashpointId; LaunchUrl = $_.LaunchUrl }
                })
            Removed = @($script:Removed)
        }
        $tmp = "$script:LibraryPath.new"
        ConvertTo-Json -InputObject $out -Depth 4 | Set-Content -LiteralPath $tmp -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $script:LibraryPath -Force
    } catch { Write-AppLog "library.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-NiceName([string]$Path) {
    <# "super_sky-hopper2.swf" -> "Super Sky Hopper 2"; "MoonMiner.swf" -> "Moon Miner". #>
    $n = [IO.Path]::GetFileNameWithoutExtension($Path)
    $n = $n -replace '[_\.]+', ' ' -replace '(?<=\S)-(?=\S)', ' '
    $n = [regex]::Replace($n, '(?<=[a-z])(?=[A-Z])|(?<=[A-Za-z])(?=\d)|(?<=\d)(?=[A-Za-z])', ' ')
    $n = ($n -replace '\s+', ' ').Trim()
    if ($n -cmatch '^[^A-Z]*$') { $n = (Get-Culture).TextInfo.ToTitleCase($n) }
    if (-not $n) { $n = [IO.Path]::GetFileName($Path) }
    return $n
}

$script:TypeWords = [ordered]@{
    'Cards and board' = 'chess|solitaire|poker|cards?|board|blackjack|checkers|draughts|backgammon|bingo|dominoes|ludo|uno|hearts|spades|cribbage|rummy|yahtzee|dice'
    'Racing'          = 'race|racer|racing|rally|kart|karts|cars?|moto|motocross|bikes?|bmx|drift|trucks?|speed|turbo|grand ?prix|nitro'
    'Sports'          = 'football|soccer|golf|tennis|basketball|cricket|snooker|pool|bowling|darts|ski|skiing|skate|skateboard|boxing|baseball|hockey|penalty|penalties|rugby|volleyball|archery|fishing|olympics?|sports?|athletics|surf'
    'Shoot-em-up'     = 'shoot|shooter|shooting|guns?|sniper|zombies?|invaders?|galaxy|aliens?|tanks?|blaster|blast|missile|bullet|warship|starship|asteroids?'
    'Strategy'        = 'tower|towers|defense|defence|td|war|wars|empire|empires|tactics?|kingdom|kingdoms|castle|siege|conquer|conquest|army|commander|colony'
    'Adventure'       = 'adventure|quest|escape|rpg|dungeon|island|mystery|legend|journey|explorer|treasure|detective|pirates?|knight'
    'Platform'        = 'platform|platformer|jump|jumper|jumping|hopper|ninja|runner|climb|run'
    'Puzzle'          = 'puzzle|puzzles|sudoku|mahjong|jigsaw|match|bejewel\w*|blocks?|brain|logic|quiz|words?|maze|bubble|bubbles|sokoban|tangram|connect|memory|crossword|lines|gems?|jewels?'
    'Arcade'          = 'pac\w*|snake|pong|breakout|pinball|frog\w*|arcade|retro|bricks?|centipede|helicopter|flappy'
}

function Get-GuessedType([string]$Name) {
    <# A type from words in the game's name; Other when nothing fits (change it on the game). #>
    $words = ' ' + (($Name.ToLowerInvariant() -replace '[^a-z0-9]+', ' ').Trim()) + ' '
    foreach ($t in $script:TypeWords.Keys) {
        if ($words -match "\s($($script:TypeWords[$t]))\s") { return $t }
    }
    return 'Other'
}

function Find-SidePicture([string]$SwfPath) {
    <# A picture with the same name beside the game (Moon Miner.swf -> Moon Miner.png or .jpg), or $null. #>
    $base = [IO.Path]::Combine([IO.Path]::GetDirectoryName($SwfPath), [IO.Path]::GetFileNameWithoutExtension($SwfPath))
    foreach ($e in $script:PictureExts) { if ([IO.File]::Exists($base + $e)) { return $base + $e } }
    return $null
}

function Update-GameImage([FlashGames.Game]$Game) {
    <# The tile's picture: the one you set, else the one beside the game, else none (the lime play tile). #>
    $path = $null
    if ($Game.Picture) { $own = Join-Path $script:PicturesDir $Game.Picture; if ([IO.File]::Exists($own)) { $path = $own } }
    if (-not $path) { $path = Find-SidePicture $Game.Path }
    $img = $null
    if ($path) { try { $img = ConvertTo-Image ([IO.File]::ReadAllBytes($path)) 360 } catch { Write-AppLog "Picture $path couldn't be read: $($_.Exception.Message)" } }
    $Game.Image = $img
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }   # no Windows look setting to read: use the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:FGP_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:FGP_LOOK -eq 'Light') { $script:Dark = $false }   # only for screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121612'; Card = '#1A1F1A'; Line = '#2D352C'; ScrollThumb = '#2D352C'; Ink = '#E8ECE6'; Soft = '#A0AA9C'; AccentInk = '#0F1A05'
       Field = '#0F130F'; Good = '#7CC134'; Warn = '#E8A93E'; Bad = '#F07178'; Shade = '#0C0F0C'; Star = '#F5C542'
       Accent = $script:DarkAccent; Fill = $script:DarkFill; Lime = $script:AccentColour; LimeTop = '#76B436'
       Select = (Get-Mix $script:DarkFill '#1A1F1A' 0.30); Hover = (Get-Mix $script:DarkFill '#1A1F1A' 0.14); Band = (Get-Mix $script:DarkFill '#121612' 0.12) }
} else {
    @{ Page = '#F3F5F0'; Card = '#FFFFFF'; Line = '#D6DCD0'; ScrollThumb = '#848D7D'; Ink = '#171C14'; Soft = '#56604F'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#2E7D1E'; Warn = '#9A5B00'; Bad = '#B3261E'; Shade = '#E4E9DE'; Star = '#D99A00'
       Accent = $script:LightAccent; Fill = $script:FillColour; Lime = $script:AccentColour; LimeTop = '#76B436'
       Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.20); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.08); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.08) }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('FgpDwm' -as [type])) { Add-Type -Namespace '' -Name 'FgpDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][FgpDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Flash-Games-Player.ico'

# Shared styles: rounded buttons (normal, accent and round), slim scroll bars (as the Home Launcher's),
# text boxes, tick boxes, round choice buttons, drop-down lists, list rows, menus, sliders and progress bars.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="SmallAccent" TargetType="Button" BasedOn="{StaticResource Accent}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Round" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Width" Value="40"/><Setter Property="Height" Value="40"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="15"/><Setter Property="Margin" Value="3,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="20" RenderTransformOrigin="0.5,0.5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.92" ScaleY="0.92"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BigRound" TargetType="Button" BasedOn="{StaticResource Round}">
      <Setter Property="Width" Value="52"/><Setter Property="Height" Value="52"/><Setter Property="FontSize" Value="20"/><Setter Property="Foreground" Value="{AccentInk}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{Fill}" CornerRadius="26" RenderTransformOrigin="0.5,0.5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.94" ScaleY="0.94"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="SlFill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Height="4" CornerRadius="2" Background="{Accent}"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Ellipse x:Name="E" Width="14" Height="14" Fill="{Accent}" Stroke="{Card}" StrokeThickness="2"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="E" Property="Width" Value="16"/><Setter TargetName="E" Property="Height" Value="16"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="IsMoveToPointEnabled" Value="True"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
        <Grid Height="20" Background="Transparent">
          <Border Height="4" CornerRadius="2" Background="{Line}" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
            <Track.Thumb><Thumb Style="{StaticResource SlThumb}"/></Track.Thumb>
            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
          </Track>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="2" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="2" Background="{Accent}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Separator">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator"><Border Height="1" Background="{Line}" Margin="6,4"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="540" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgAlt" MinWidth="84" Visibility="Collapsed"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppChoice {
    <# A message or a question. Returns 'Yes' (the first button), 'Alt' (the middle one, with -AltText) or 'No'. #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$AltText, [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $alt = $w.FindName('MsgAlt'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($AltText) { $alt.Content = $AltText; $alt.Visibility = 'Visible' }
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = 'No'
    $yes.Add_Click({ $script:MsgAnswer = 'Yes'; [Windows.Window]::GetWindow($this).Close() })
    $alt.Add_Click({ $script:MsgAnswer = 'Alt'; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Show-AppMessage {
    <# A message, or a yes/no question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText, [Windows.Window]$Owner = $script:Window)
    return ((Show-AppChoice -Text $Text -Title $Title -YesText $YesText -NoText $NoText -Owner $Owner) -eq 'Yes')
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="500">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <TextBlock x:Name="AboutCredit" Margin="0,4,0,0" Foreground="{Soft}" TextWrapping="Wrap"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Flash-Games-Player.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutData').Text         = "Your settings, library and pictures: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutCredit').Text       = 'Games play in Ruffle (ruffle.rs), the free Flash Player emulator, which has its own MIT and Apache 2.0 licences. No games come with this app. Flash is a trademark of Adobe.'
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Flash Games Player keeps your Flash games (.swf files) in one tidy library with pictures, types and favourites, and plays them in Ruffle, the free Flash Player emulator. Flash itself was switched off in 2020; Ruffle plays most of the old games safely on today's Windows. No games come with the app: it plays the ones you already have.
## Getting started
The first time, the library is empty: the app never picks a folder for you. Press Add... and choose Add a folder of games (every .swf file in it, and in the folders inside it, goes in the library) or Add game files (just the ones you pick). Then pick a game and press Play, or double-click it.
## Ruffle
Play needs Ruffle. If it isn't on this PC, the app offers Get Ruffle: it downloads the newest Windows build from Ruffle's own GitHub releases (about 20 MB) into %LOCALAPPDATA%\Flash Games Player\Ruffle. Nothing is installed and no Windows settings change.
- If you already have Ruffle, press Browse... and pick your ruffle.exe instead.
- Settings has Get or update Ruffle to check for a newer one; the bottom bar shows which Ruffle is used.
Ruffle runs each game in its own window. Its menu bar (unless you hide it in Settings) has full screen, volume and more. Some newer games (ActionScript 3) may not work yet in Ruffle: it gets better every month, so updating Ruffle can help.

=== Getting games
## Where to get games
No games yet? The Flashpoint Archive (https://flashpointarchive.org) is a free, volunteer-run archive of old web games, with many thousands of Flash games.
## Importing from Flashpoint
Import from the Flashpoint Archive (in Add..., or Import from Flashpoint... on the empty library) searches it for Flash games.
1. Type a game's name, a maker or a kind of game and press Search (More results shows the next ones).
2. Tick the games you want and press Import ticked. Untick all takes every tick off.
3. One at a time, each game is downloaded from the archive into its own folder (Documents\Flash Games unless you choose another with Change...), with all of its files kept where the game expects them, gets its picture, name, maker, year and a type from its tags, and goes in your library.
Games already in your library are marked and can't be ticked. Stop ends it after the game being downloaded.
## Where imported games go
To save imported games somewhere else, use Settings > Games from the Flashpoint Archive (or Change... in the import window); Open shows the folder and the cross goes back to Documents\Flash Games. When you change it you're asked whether to move the games already imported: each game's folder moves as it is and the library follows. Games you added from your own folders are never moved.
## Playing imported games
Imported games are played from their old web address, as on the Flashpoint launcher: while one plays, this app hands Ruffle the game's files from its folder, so games that check which site they're on still start.
- Some games get the rest of their files from the archive the first time you play them (be online then); they're kept in the game's folder for next time.
- Keep this app open while a Flashpoint game plays.
- Games that aren't Flash, or that don't start from a .swf file, are left out with the reason.
The games belong to their makers: you download them from the Flashpoint Archive for your own play, and none come with this app. Find games... (in Add...) opens the archive's website; From: Flashpoint Archive in a game's details opens its page there.

=== The library
## The library
- All games shows everything; Favourites the ones with a star; Recent the ones you played, last played first.
- Type on the left shows just one kind of game, with how many there are.
- Search finds games by name or file name; Clear (or Esc) empties it.
- Sort by name, most played or newest added.
## Pictures
Each tile shows the game's picture: a picture with the same name beside the game (Moon Miner.swf and Moon Miner.png or .jpg), or one you set with Set picture... (the app keeps a copy). Remove picture (in the details, or on the right-click menu) takes away the app's copy, and the tile goes back to the picture beside the game, if there is one. Games with no picture get the lime play tile.
## A game's details
Pick a game to see its details at the bottom: change its name (press Enter), its type, give it a star, see how many times it has been played and when, the file and its size, and what the file says about itself (Flash version, size and speed). Open folder shows the file in File Explorer. Right-click a tile for the same things.
- Types are guessed from the game's name when it's added (Other when nothing fits); change them any time.
- Remove from library takes a game out of the list; the file isn't touched, and a rescan won't put it back (add the file again with Add game files if you change your mind).
- A game whose file has gone is shown faded with File missing.

=== More
## Settings
- Games folders: Add folder... and Remove folder add or take away folders (removing one takes its games out of the library, never the files), and Rescan now looks in them again for new games; these count straight away. The app also looks for new games each time it starts.
- Ruffle: which ruffle.exe to use, Browse..., and Get or update Ruffle.
- Playing: start games full screen, hide Ruffle's menu bar, how the game fills the window (scale), quality and volume. Options the Ruffle in use doesn't have are left out.
- Look: Light, Dark or the same as Windows (used from the next start).
Settings stays open after Save; Close shuts it.
## Keyboard
- Enter: play the game picked.
- F2: rename it.
- Delete: remove it from the library.
- Ctrl+F: search. Esc in the search box: clear it.
- F1: this Help.
## Where your things are kept
Settings, the library and your pictures are in %APPDATA%\Flash Games Player (settings.json, library.json, pictures). Ruffle, when the app gets it, is in %LOCALAPPDATA%\Flash Games Player\Ruffle. Your games are only read, never changed or moved. Game saves are kept by Ruffle itself, in its own folder.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region RUFFLE
# ---------------------------------------------------------------------------
#  Ruffle: finding it, what it can do, starting a game, and getting or updating it
# ---------------------------------------------------------------------------
$script:RuffleInfo = $null

function Find-Ruffle {
    <# ruffle.exe: the one chosen in Settings, else the app's own copy, else on the PATH, else where
       winget, scoop or an installer put it. $null when there's none. #>
    $s = [string]$script:Settings.RufflePath
    if ($s -and [IO.File]::Exists($s)) { return $s }
    $own = Join-Path $script:OwnRuffleDir 'ruffle.exe'
    if ([IO.File]::Exists($own)) { return $own }
    if ($env:FGP_LOCAL_DIR) { return $null }   # tests look only in the test folder
    $c = Get-Command ruffle.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($p in @("$env:LOCALAPPDATA\Microsoft\WinGet\Links\ruffle.exe", "$env:ProgramFiles\Ruffle\ruffle.exe", "${env:ProgramFiles(x86)}\Ruffle\ruffle.exe",
            "$env:LOCALAPPDATA\Programs\Ruffle\ruffle.exe", "$env:USERPROFILE\scoop\shims\ruffle.exe")) {
        if ($p -and [IO.File]::Exists($p)) { return $p }
    }
    $wg = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path -LiteralPath $wg) {
        $hit = Get-ChildItem -LiteralPath $wg -Directory -Filter '*Ruffle*' -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Filter 'ruffle.exe' -Recurse -Depth 3 -ErrorAction SilentlyContinue } | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

function Invoke-RuffleText([string]$Exe, [string]$Argument) {
    <# What ruffle.exe prints for --version or --help (it closes straight after), or ''. #>
    try {
        $si = New-Object Diagnostics.ProcessStartInfo $Exe, $Argument
        $si.UseShellExecute = $false; $si.CreateNoWindow = $true; $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
        $p = [Diagnostics.Process]::Start($si)
        $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch { Write-Verbose 'gone' }; return '' }
        $text = ''
        if ($out.Wait(2000)) { $text = $out.Result }
        if (-not $text.Trim() -and $err.Wait(1000)) { $text = $err.Result }
        return $text
    } catch { Write-AppLog "ruffle.exe $Argument : $($_.Exception.Message)"; return '' }
}

function Format-RuffleTag([string]$Tag) {
    <# v0.8.0 -> 0.8.0, nightly-2026-12-17 -> nightly 2026-12-17 #>
    $t = ($Tag -replace '^v(?=\d)', '').Trim()
    return ($t -replace '^nightly-', 'nightly ')
}

function Get-RuffleInfo {
    <# The Ruffle in use: Path, Version (text) and Help (what --help printed, to see which options it has).
       Kept until the file changes. #>
    $exe = Find-Ruffle
    if (-not $exe) { $script:RuffleInfo = $null; return $null }
    $stamp = "$exe|$([IO.File]::GetLastWriteTimeUtc($exe).Ticks)"
    if ($script:RuffleInfo -and $script:RuffleInfo.Stamp -eq $stamp) { return $script:RuffleInfo }
    $ver = ''
    $vf = Join-Path (Split-Path -Parent $exe) 'version.txt'
    if ([IO.File]::Exists($vf)) { $ver = Format-RuffleTag ((Get-Content -LiteralPath $vf -TotalCount 1) -as [string]) }
    if (-not $ver) {
        $v = (Invoke-RuffleText $exe '--version').Trim()
        if ($v) { $ver = (($v -split '\s+')[-1]) }
    }
    if (-not $ver) { try { $ver = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe).ProductVersion } catch { $ver = '' <# no version in the file #> } }
    $script:RuffleInfo = [pscustomobject]@{ Path = $exe; Version = [string]$ver; Help = (Invoke-RuffleText $exe '--help'); Stamp = $stamp; Own = ($exe -like "$script:OwnRuffleDir\*") }
    return $script:RuffleInfo
}

function Test-RuffleOption([string]$Option) {
    <# Has the Ruffle in use got this option? If its --help couldn't be read, assume it has (today's Ruffle has them all). #>
    $i = Get-RuffleInfo
    if (-not $i -or -not $i.Help) { return $true }
    return ($i.Help -match "(?m)$([regex]::Escape($Option))\b")
}

function Get-RuffleArgument {
    <# The Playing options from Settings, as Ruffle command-line options (only the ones this Ruffle has).
       A game from the Flashpoint Archive is also told its old web address, so games that check where they are still start. #>
    param([FlashGames.Game]$Game)
    $a = New-Object Collections.ArrayList
    if ($Game -and $Game.LaunchUrl -and (Test-RuffleOption '--spoof-url')) { [void]$a.AddRange(@('--spoof-url', $Game.LaunchUrl)) }
    $s = $script:Settings
    if ($s.Fullscreen -and (Test-RuffleOption '--fullscreen')) { [void]$a.Add('--fullscreen') }
    if ($s.NoMenu -and (Test-RuffleOption '--no-gui')) { [void]$a.Add('--no-gui') }
    if ($s.Scale -and (Test-RuffleOption '--scale')) { [void]$a.AddRange(@('--scale', $s.Scale)) }
    if ($s.Quality -and (Test-RuffleOption '--quality')) { [void]$a.AddRange(@('--quality', $s.Quality)) }
    if ($s.Volume -lt 100 -and (Test-RuffleOption '--volume')) { [void]$a.AddRange(@('--volume', ($s.Volume / 100).ToString('0.##', [Globalization.CultureInfo]::InvariantCulture))) }
    return @($a)
}

function Show-RuffleMissing {
    <# No Ruffle: get it, or browse to one. $true when there's one to use now. #>
    $c = Show-AppChoice -Title 'Ruffle is needed' -Text "Flash games play in Ruffle, the free Flash Player emulator, and it isn't on this PC (or the app can't find it).`n`nGet Ruffle downloads the newest Windows build from Ruffle's own GitHub releases (about 20 MB) into the app's own folder. Nothing is installed and no Windows settings change.`n`nAlready have it? Browse to your ruffle.exe." -YesText 'Get Ruffle' -AltText 'Browse...' -NoText 'Cancel'
    if ($c -eq 'Yes') { return (Show-GetRuffle) }
    if ($c -eq 'Alt') { return (Select-RuffleExe) }
    return $false
}

function Select-RuffleExe([Windows.Window]$Owner = $script:Window) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Where is ruffle.exe?'
    $dlg.Filter = 'Ruffle (ruffle.exe)|ruffle.exe|Programs (*.exe)|*.exe'
    if ($script:Settings.RufflePath) { $dlg.InitialDirectory = Split-Path -Parent $script:Settings.RufflePath }
    if (-not $dlg.ShowDialog($Owner)) { return $false }
    $script:Settings.RufflePath = $dlg.FileName
    Save-AppSetting
    Update-RuffleStatus
    return $true
}

function Update-RuffleStatus {
    $i = Get-RuffleInfo
    if (-not $script:UI) { return }
    if ($i) {
        $v = if ($i.Version) { "Ruffle $($i.Version)" } else { 'Ruffle' }
        $script:UI.TxtRuffle.Text = "$v found"
        $script:UI.TxtRuffle.ToolTip = $i.Path
        $script:UI.DotRuffle.Fill = Get-Brush 'Good'
        $script:UI.BtnGetRuffle.Visibility = 'Collapsed'
    } else {
        $script:UI.TxtRuffle.Text = 'Ruffle not found'
        $script:UI.TxtRuffle.ToolTip = 'Games need Ruffle, the free Flash Player emulator, to play.'
        $script:UI.DotRuffle.Fill = Get-Brush 'Warn'
        $script:UI.BtnGetRuffle.Visibility = 'Visible'
    }
}

function Get-RuffleAsset($Release) {
    <# The Windows zip in a release (64-bit Windows: x86_64), or $null. #>
    $want = if ([Environment]::Is64BitOperatingSystem) { 'windows-x86_64\.zip$' } else { 'windows-x86_32\.zip$' }
    return (@($Release.assets) | Where-Object { $_.name -match $want } | Select-Object -First 1)
}

function Install-Ruffle([string]$Zip, [string]$Tag) {
    <# Unpacks the downloaded zip into the app's own Ruffle folder, replacing the old copy. '' when it worked, else why not. #>
    $new = Join-Path $script:LocalDir 'Ruffle.new'
    $old = Join-Path $script:LocalDir 'Ruffle.old'
    try {
        foreach ($d in $new, $old) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
        [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $new)
        $exe = Get-ChildItem -LiteralPath $new -Filter 'ruffle.exe' -Recurse | Select-Object -First 1
        if (-not $exe) { Remove-Item -LiteralPath $new -Recurse -Force; return "the download has no ruffle.exe in it" }
        $top = $exe.DirectoryName
        if ($top -ne $new) { $new = $top }   # the zip had a folder inside it
        if (Test-Path -LiteralPath $script:OwnRuffleDir) {
            try { Rename-Item -LiteralPath $script:OwnRuffleDir -NewName 'Ruffle.old' }
            catch { Write-AppLog "Couldn't move the old Ruffle aside: $($_.Exception.Message)"; return "the old Ruffle is still in use. Close any Ruffle windows (games) and try again" }
        }
        Move-Item -LiteralPath $new -Destination $script:OwnRuffleDir
        Set-Content -LiteralPath (Join-Path $script:OwnRuffleDir 'version.txt') -Value $Tag -Encoding UTF8
        foreach ($d in (Join-Path $script:LocalDir 'Ruffle.new'), $old) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue } }
        Remove-Item -LiteralPath $Zip -Force -ErrorAction SilentlyContinue
        return ''
    } catch {
        if (-not (Test-Path -LiteralPath $script:OwnRuffleDir) -and (Test-Path -LiteralPath $old)) { Rename-Item -LiteralPath $old -NewName 'Ruffle' -ErrorAction SilentlyContinue }
        return $_.Exception.Message
    }
}

function Show-GetRuffle([Windows.Window]$Owner = $script:Window) {
    <# Get or update Ruffle: looks up the newest Windows build on GitHub, then downloads and unpacks it on request.
       $true when a Ruffle was put in place. #>
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="580" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock Text="Get or update Ruffle" FontSize="18" FontWeight="SemiBold"/>
    <TextBlock TextWrapping="Wrap" LineHeight="21" Margin="0,8,0,0" Foreground="{Soft}">Ruffle is the free Flash Player emulator that plays the games. This gets the newest Windows build from Ruffle's own GitHub releases (github.com/ruffle-rs/ruffle) into the app's own folder. Nothing is installed and no Windows settings change.</TextBlock>
    <Grid Margin="0,16,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="130"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
      <TextBlock Text="You have" Foreground="{Soft}" Margin="0,0,0,6"/>
      <TextBlock x:Name="GrHave" Grid.Column="1" TextWrapping="Wrap" Margin="0,0,0,6"/>
      <TextBlock Grid.Row="1" Text="Newest" Foreground="{Soft}" Margin="0,0,0,6"/>
      <TextBlock x:Name="GrNewest" Grid.Row="1" Grid.Column="1" TextWrapping="Wrap" Margin="0,0,0,6"/>
      <TextBlock Grid.Row="2" Text="Goes into" Foreground="{Soft}"/>
      <TextBlock x:Name="GrWhere" Grid.Row="2" Grid.Column="1" TextWrapping="Wrap"/>
    </Grid>
    <ProgressBar x:Name="GrBar" Margin="0,18,0,0" Height="6"/>
    <TextBlock x:Name="GrStatus" TextWrapping="Wrap" Margin="0,8,0,0" MinHeight="20"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
      <Button x:Name="GrGo" Style="{StaticResource Accent}" Content="Download" MinWidth="110" IsDefault="True" IsEnabled="False"/>
      <Button x:Name="GrClose" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = 'Get or update Ruffle'
    $g = @{}
    foreach ($n in 'GrHave', 'GrNewest', 'GrWhere', 'GrBar', 'GrStatus', 'GrGo', 'GrClose') { $g[$n] = $w.FindName($n) }
    $script:GetRuffle = @{ Ui = $g; Window = $w; Phase = 'Latest'; Fetch = $null; Asset = $null; Tag = ''; Zip = ''; Done = $false }
    $info = Get-RuffleInfo
    $g.GrHave.Text = if (-not $info) { 'No Ruffle yet' } elseif ($info.Own) { "Ruffle $($info.Version) (the app's own copy)" } else { "Ruffle $($info.Version) at $($info.Path)" }
    $g.GrWhere.Text = $script:OwnRuffleDir
    $g.GrNewest.Text = 'Looking...'
    $g.GrBar.IsIndeterminate = $true

    $start = {
        param([string]$Url, [string]$Path)
        $f = New-Object FlashGames.Fetch
        $script:GetRuffle.Fetch = $f
        $f.Start($Url, $Path)
    }
    $script:GetRuffle.StartFetch = $start
    & $start "$script:RuffleApi/releases/latest" $null

    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:GetRuffle.Timer = $timer
    $timer.Add_Tick({
            $st = $script:GetRuffle; $u = $st.Ui; $f = $st.Fetch
            if (-not $f -or $f.State -le 1) {
                if ($f -and $st.Phase -eq 'Download' -and $f.Total -gt 0) {
                    $u.GrBar.IsIndeterminate = $false; $u.GrBar.Value = 100.0 * $f.Got / $f.Total
                    $u.GrStatus.Text = 'Downloading... {0} of {1}' -f (Format-Size $f.Got), (Format-Size $f.Total)
                }
                return
            }
            $st.Fetch = $null
            try {
                switch ($st.Phase) {
                    { $_ -in 'Latest', 'List' } {
                        $rel = $null
                        if ($f.State -eq 2) {
                            $j = $f.Text | ConvertFrom-Json
                            if ($st.Phase -eq 'Latest') { if (Get-RuffleAsset $j) { $rel = $j } }
                            else { $rel = @($j) | Where-Object { Get-RuffleAsset $_ } | Select-Object -First 1 }
                        }
                        if (-not $rel -and $st.Phase -eq 'Latest') {
                            # No full release with a Windows build: the newest nightly build instead.
                            $st.Phase = 'List'; & $st.StartFetch "$script:RuffleApi/releases?per_page=15" $null; return
                        }
                        $u.GrBar.IsIndeterminate = $false; $u.GrBar.Value = 0
                        if (-not $rel) {
                            $why = if ($f.State -eq 3) { $f.Error } else { 'no Windows build was found' }
                            $u.GrNewest.Text = "Couldn't look it up ($why)."
                            $u.GrStatus.Text = 'Check the internet connection and try again, or get Ruffle from ruffle.rs and use Browse... in Settings.'
                            $u.GrStatus.Foreground = Get-Brush 'Bad'
                            $u.GrGo.Content = 'Try again'; $u.GrGo.IsEnabled = $true; $st.Phase = 'Retry'
                            return
                        }
                        $asset = Get-RuffleAsset $rel
                        $st.Asset = $asset; $st.Tag = [string]$rel.tag_name
                        $kind = if ($rel.prerelease) { ' (a nightly build: there is no full release with a Windows build)' } else { '' }
                        $u.GrNewest.Text = "Ruffle $(Format-RuffleTag $st.Tag), $(Format-Size $asset.size)$kind"
                        $have = Get-RuffleInfo
                        if ($have -and $have.Own -and (Format-RuffleTag $st.Tag) -eq $have.Version) {
                            $u.GrStatus.Text = 'You have the newest Ruffle.'
                            $u.GrStatus.Foreground = Get-Brush 'Good'
                            $u.GrGo.Content = 'Download again'
                        } elseif ($have -and $have.Own) { $u.GrGo.Content = 'Update' }
                        $u.GrGo.IsEnabled = $true; $st.Phase = 'Ready'
                    }
                    'Download' {
                        if ($f.State -eq 4) { Remove-Item -LiteralPath $st.Zip -Force -ErrorAction SilentlyContinue; return }
                        if ($f.State -eq 3) {
                            Remove-Item -LiteralPath $st.Zip -Force -ErrorAction SilentlyContinue
                            $u.GrStatus.Text = "The download stopped: $($f.Error). Try again."
                            $u.GrStatus.Foreground = Get-Brush 'Bad'
                            $u.GrGo.Content = 'Try again'; $u.GrGo.IsEnabled = $true; $st.Phase = 'Ready'
                            return
                        }
                        $u.GrBar.Value = 100
                        $u.GrStatus.Text = 'Unpacking...'
                        $st.Window.Cursor = 'Wait'
                        $err = Install-Ruffle $st.Zip $st.Tag
                        $st.Window.Cursor = $null
                        if ($err) {
                            $u.GrStatus.Text = "Ruffle couldn't be put in place: $err."
                            $u.GrStatus.Foreground = Get-Brush 'Bad'
                            $u.GrGo.Content = 'Try again'; $u.GrGo.IsEnabled = $true; $st.Phase = 'Ready'
                            Write-AppLog "Install Ruffle: $err"
                            return
                        }
                        if ($script:Settings.RufflePath) { $script:Settings.RufflePath = ''; Save-AppSetting }   # use the one just downloaded
                        $script:RuffleInfo = $null
                        Update-RuffleStatus
                        $st.Done = $true
                        $i = Get-RuffleInfo
                        $u.GrHave.Text = "Ruffle $($i.Version) (the app's own copy)"
                        $u.GrStatus.Text = "Ruffle $(Format-RuffleTag $st.Tag) is ready. Have fun!"
                        $u.GrStatus.Foreground = Get-Brush 'Good'
                        $u.GrGo.Visibility = 'Collapsed'; $u.GrClose.Content = 'Close'; $u.GrClose.Margin = '0'
                        Write-AppLog "Ruffle $($st.Tag) downloaded to $script:OwnRuffleDir"
                        $st.Phase = 'Done'
                    }
                }
            } catch {
                Write-AppLog "Get Ruffle: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
                $u.GrStatus.Text = "Something went wrong: $($_.Exception.Message)"
                $u.GrStatus.Foreground = Get-Brush 'Bad'
                $u.GrBar.IsIndeterminate = $false
            }
        })
    $g.GrGo.Add_Click({
            $st = $script:GetRuffle; $u = $st.Ui
            $u.GrStatus.Foreground = Get-Brush 'Ink'
            if ($st.Phase -eq 'Retry') {
                $st.Phase = 'Latest'; $u.GrNewest.Text = 'Looking...'; $u.GrStatus.Text = ''; $u.GrBar.IsIndeterminate = $true; $u.GrGo.IsEnabled = $false
                & $st.StartFetch "$script:RuffleApi/releases/latest" $null
                return
            }
            if (-not (Test-Path -LiteralPath $script:LocalDir)) { New-Item -ItemType Directory -Path $script:LocalDir -Force | Out-Null }
            $st.Zip = Join-Path $script:LocalDir $st.Asset.name
            $st.Phase = 'Download'; $u.GrGo.IsEnabled = $false; $u.GrBar.Value = 0; $u.GrBar.IsIndeterminate = $true
            $u.GrStatus.Text = 'Downloading...'
            & $st.StartFetch ([string]$st.Asset.browser_download_url) $st.Zip
        })
    $g.GrClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $w.Add_Closing({ $st = $script:GetRuffle; if ($st.Fetch) { $st.Fetch.Cancel() }; $st.Timer.Stop() })
    $timer.Start()
    [void]$w.ShowDialog()
    return [bool]$script:GetRuffle.Done
}

function Get-FlashpointRoot([FlashGames.Game]$Game) {
    <# The folder a Flashpoint game was unpacked into (its files sit in <folder>\<web site>\<path>), or '' for your own games. #>
    if (-not $Game.FlashpointId -or -not $Game.LaunchUrl) { return '' }
    $rel = Get-LaunchPath $Game.LaunchUrl
    if (-not $rel -or -not $Game.Path.EndsWith("\$rel", [StringComparison]::OrdinalIgnoreCase)) { return '' }
    return $Game.Path.Substring(0, $Game.Path.Length - $rel.Length - 1)
}

function Stop-GameServer {
    <# Stops the file servers of Flashpoint games that have finished. With -All, every one (the app is closing). #>
    param([switch]$All)
    foreach ($s in @($script:Servers)) {
        $done = $true
        try { $done = $s.Process.HasExited } catch { Write-Verbose 'gone' }
        if ($All -or $done) { $s.Server.Stop(); $script:Servers.Remove($s) }
    }
}

function Start-Game([FlashGames.Game]$Game) {    if (-not $Game) { return }
    if (-not [IO.File]::Exists($Game.Path)) {
        $Game.Missing = $true
        [void](Show-AppMessage "$($Game.Name) can't be played: its file has gone.`n`n$($Game.Path)`n`nIf it was moved, add it again from its new place (and remove this one from the library).")
        return
    }
    Stop-GameServer
    $exe = Find-Ruffle
    if (-not $exe) {
        if (-not (Show-RuffleMissing)) { return }
        $exe = Find-Ruffle
        if (-not $exe) { return }
    }
    $list = @(Get-RuffleArgument $Game) + @($Game.Path)
    $server = $null
    $root = Get-FlashpointRoot $Game
    if ($root -and (Test-RuffleOption '--proxy')) {
        # A Flashpoint game: start it from its old web address, with its files served from its folder
        # (and, if it needs more, from the archive's copy of the old site). See FlashGames.GameServer.
        try {
            $server = [FlashGames.GameServer]::Start($root, $script:FpLegacyUrl, $script:LogPath)
            $list = @('--proxy', "http://127.0.0.1:$($server.Port)") + @(Get-RuffleArgument) + @($Game.LaunchUrl)
        } catch {
            Write-AppLog "Game file server: $($_.Exception.Message)"
            $server = $null
        }
    }
    $argText = ($list | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    try {
        $si = New-Object Diagnostics.ProcessStartInfo $exe, $argText
        $si.UseShellExecute = $false
        $si.WorkingDirectory = Split-Path -Parent $Game.Path   # games that load files beside them find them
        $proc = [Diagnostics.Process]::Start($si)
        if ($server) { [void]$script:Servers.Add([pscustomobject]@{ Server = $server; Process = $proc; Name = $Game.Name }) }
    } catch {
        if ($server) { $server.Stop() }
        Write-AppLog "Play $($Game.Path): $($_.Exception.Message)"
        [void](Show-AppMessage "Ruffle couldn't be started:`n`n$($_.Exception.Message)`n`n$exe")
        return
    }
    $Game.Plays++
    $Game.LastPlayed = Get-Date
    Save-Library
    Write-AppLog "Played $($Game.Path) ($argText)"
    Set-Status "Started $($Game.Name) in Ruffle."
    if ($script:Settings.Tab -eq 'Recent' -or $script:Settings.Sort -eq 'Plays') { Update-View }
}
#endregion RUFFLE

#region LIBRARY
# ---------------------------------------------------------------------------
#  Adding, scanning and taking games out
# ---------------------------------------------------------------------------
function Add-GameFile([string]$Path, [string]$Folder = '') {
    <# A new game in the library (unless it's already there). Returns it, or $null. #>
    foreach ($g in $script:Games) { if ($g.Path -eq $Path) { return $null } }
    $o = New-Object FlashGames.Game
    $o.Id = [guid]::NewGuid().ToString('N')
    $o.Path = $Path
    $o.Folder = $Folder
    $o.Name = Get-NiceName $Path
    $o.Type = Get-GuessedType $o.Name
    $o.Added = Get-Date
    try { $o.Size = ([IO.FileInfo]$Path).Length } catch { $o.Size = 0 }   # size unknown: shown as 0
    Update-GameImage $o
    [void]$script:Games.Add($o)
    return $o
}

function Get-SwfInFolder([string]$Folder) {
    <# Every .swf in a folder and the folders inside it; folders that can't be read are skipped. #>
    $found = New-Object Collections.ArrayList
    $todo = New-Object Collections.Stack
    $todo.Push($Folder)
    while ($todo.Count) {
        $d = $todo.Pop()
        try { foreach ($f in [IO.Directory]::EnumerateFiles($d, '*.swf')) { [void]$found.Add($f) } } catch { Write-AppLog "Can't read $d : $($_.Exception.Message)" }
        try { foreach ($s in [IO.Directory]::EnumerateDirectories($d)) { $todo.Push($s) } } catch { Write-Verbose "no subfolders in $d" }
    }
    return @($found)
}

function Invoke-Scan([string[]]$Folder = @($script:Settings.Folders)) {
    <# New games from the games folders, and which games' files have gone. Returns how many were added. #>
    $have = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($g in $script:Games) { [void]$have.Add($g.Path) }
    $added = 0
    if ($script:Window) { $script:Window.Cursor = 'Wait' }
    try {
        foreach ($f in @($Folder)) {
            if (-not $f) { continue }
            if (-not [IO.Directory]::Exists($f)) { Write-AppLog "Games folder not there: $f"; continue }
            foreach ($p in (Get-SwfInFolder $f)) {
                if ($have.Contains($p) -or $script:Removed.Contains($p)) { continue }
                [void]$have.Add($p)
                if (-not [FlashGames.Swf]::IsFlash($p)) { Write-AppLog "Not a Flash file, left out: $p"; continue }
                if (Add-GameFile $p $f) { $added++ }
            }
        }
        foreach ($g in $script:Games) {
            $there = [IO.File]::Exists($g.Path)
            if ($g.Missing -ne (-not $there)) { $g.Missing = -not $there }
            if ($there -and -not $g.Size) { try { $g.Size = ([IO.FileInfo]$g.Path).Length } catch { Write-Verbose 'size' } }
        }
    } finally { if ($script:Window) { $script:Window.Cursor = $null } }
    Save-Library
    return $added
}

function Add-GamesFolder([Windows.Window]$Owner = $script:Window) {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Choose a folder of Flash games'
    if (@($script:Settings.Folders).Count) { $dlg.SelectedPath = @($script:Settings.Folders)[-1] }
    if ($dlg.ShowDialog($Owner) -ne 'OK') { return }
    $f = $dlg.SelectedPath.TrimEnd('\')
    if ($f.Length -eq 2) { $f += '\' }   # a whole drive, such as G:\
    if (-not (@($script:Settings.Folders) -contains $f)) { $script:Settings.Folders = @(@($script:Settings.Folders) + $f); Save-AppSetting }
    $n = Invoke-Scan @($f)
    Update-View; Update-Types
    $total = @($script:Games | Where-Object { $_.Folder -eq $f }).Count
    if ($total -eq 0) { Set-Status "No Flash games (.swf files) were found in $f. It stays in your games folders, so games put there later show up." 'Warn' }
    else { Set-Status ("Added {0} from {1} ({2} in that folder)." -f (Format-Count $n 'game'), $f, $total) }
}

function Add-GameFiles([Windows.Window]$Owner = $script:Window) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Pick Flash games to add'
    $dlg.Filter = 'Flash games (*.swf)|*.swf'
    $dlg.Multiselect = $true
    if (-not $dlg.ShowDialog($Owner)) { return }
    $n = 0; $last = $null; $bad = 0
    foreach ($p in $dlg.FileNames) {
        if (-not [FlashGames.Swf]::IsFlash($p)) { $bad++; continue }
        [void]$script:Removed.Remove($p)
        $g = Add-GameFile $p ''
        if ($g) { $n++; $last = $g }
    }
    Save-Library
    Update-View; Update-Types
    if ($last) { Select-Game $last }
    if ($bad) { Set-Status ("Added {0}. {1} left out: not Flash games (they don't start like a .swf file)." -f (Format-Count $n 'game'), $(if ($bad -eq 1) { '1 file was' } else { "$bad files were" })) 'Warn' }
    else { Set-Status ("Added {0}." -f (Format-Count $n 'game')) }
}

function Remove-GamesFolder([string]$Folder, [Windows.Window]$Owner = $script:Window) {
    $games = @($script:Games | Where-Object { $_.Folder -eq $Folder })
    if ($games.Count) {
        $ok = Show-AppMessage -Owner $Owner -Title 'Remove folder' -Text ("Remove this games folder?`n`n$Folder`n`nIts {0} come out of the library (with their stars, types and play counts). The files themselves aren't touched." -f (Format-Count $games.Count 'game')) -YesText 'Remove folder' -NoText 'Cancel'
        if (-not $ok) { return $false }
    }
    foreach ($g in $games) { Remove-OwnPicture $g; [void]$script:Games.Remove($g) }
    foreach ($r in @($script:Removed)) { if ($r -like "$($Folder.TrimEnd('\'))\*") { [void]$script:Removed.Remove($r) } }
    $script:Settings.Folders = @(@($script:Settings.Folders) | Where-Object { $_ -ne $Folder })
    Save-AppSetting; Save-Library
    Update-View; Update-Types
    Set-Status "Removed the games folder $Folder."
    return $true
}

function Remove-Game([FlashGames.Game]$Game) {
    if (-not $Game) { return }
    $ok = Show-AppMessage -Title 'Remove from library' -Text "Take $($Game.Name) out of the library?`n`nThe file isn't touched:`n$($Game.Path)" -YesText 'Remove' -NoText 'Cancel'
    if (-not $ok) { return }
    if ($Game.Folder) { [void]$script:Removed.Add($Game.Path) }   # so a rescan doesn't put it back
    Remove-OwnPicture $Game
    [void]$script:Games.Remove($Game)
    Save-Library
    Update-View; Update-Types
    Set-Status "Took $($Game.Name) out of the library."
}

function Remove-OwnPicture([FlashGames.Game]$Game) {
    if (-not $Game.Picture) { return }
    $p = Join-Path $script:PicturesDir $Game.Picture
    try { if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) } } catch { Write-AppLog "Couldn't delete $p : $($_.Exception.Message)" }
    $Game.Picture = ''
}

function Set-GamePicture([FlashGames.Game]$Game) {
    if (-not $Game) { return }
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = "A picture for $($Game.Name)"
    $dlg.Filter = 'Pictures (*.png;*.jpg;*.jpeg;*.gif;*.bmp)|*.png;*.jpg;*.jpeg;*.gif;*.bmp'
    if ([IO.Directory]::Exists((Split-Path -Parent $Game.Path))) { $dlg.InitialDirectory = Split-Path -Parent $Game.Path }
    if (-not $dlg.ShowDialog($script:Window)) { return }
    if (-not (ConvertTo-Image ([IO.File]::ReadAllBytes($dlg.FileName)) 64)) { [void](Show-AppMessage "That file isn't a picture the app can show."); return }
    Remove-OwnPicture $Game
    $name = $Game.Id + [IO.Path]::GetExtension($dlg.FileName).ToLowerInvariant()
    Copy-Item -LiteralPath $dlg.FileName -Destination (Join-Path $script:PicturesDir $name) -Force
    $Game.Picture = $name
    Update-GameImage $Game
    Save-Library
    Update-Details
    Set-Status "New picture for $($Game.Name)."
}

function Open-Flashpoint {
    <# The Flashpoint Archive website, in the web browser. #>
    try { Start-Process $script:FlashpointUrl; Set-Status "Opened $script:FlashpointUrl in your web browser." }
    catch { Set-Status "Couldn't open $($script:FlashpointUrl): $($_.Exception.Message)" 'Bad' }
}

function Format-Count([int]$N, [string]$Word) { if ($N -eq 1) { return "1 $Word" } return "$N $($Word)s" }
#endregion LIBRARY

#region FLASHPOINT
# ---------------------------------------------------------------------------
#  Import from the Flashpoint Archive (flashpointarchive.org), a free archive of old web games.
#  There's no public search service any more, so this reads the archive's own public web pages:
#    search:  flashpointarchive.org/search (Flash platform, games library, no adult entries)
#    a game:  ooooooooo.ooo/?id=<id> (the archive's web player page), which names its game data zip
#             (download.unstable.life/gib-roms/Games/...) and its launch address.
#  One download at a time. The games belong to their makers; the user downloads them from the archive.
# ---------------------------------------------------------------------------
$script:FpSearchUrl = 'https://flashpointarchive.org/search'
$script:FpGameUrl   = 'https://ooooooooo.ooo/?id='
$script:FpViewUrl   = 'https://flashpointarchive.org/view?id='
$script:FpLogoUrl   = 'https://infinity.unstable.life/images/Logos/'
$script:FpLegacyUrl = 'https://infinity.unstable.life/Flashpoint/Legacy/htdocs'   # the archive's copy of old web sites
$script:Servers = New-Object Collections.ArrayList   # file servers of Flashpoint games being played
if ($env:FGP_FP_BASE) {   # tests: a stand-in for all three sites
    $script:FpSearchUrl = "$env:FGP_FP_BASE/search"; $script:FpGameUrl = "$env:FGP_FP_BASE/game?id="; $script:FpLegacyUrl = "$env:FGP_FP_BASE/htdocs"; $script:FpLogoUrl = "$env:FGP_FP_BASE/images/Logos/"
}

function Get-ImportDir {
    if ($script:Settings.ImportDir) { return $script:Settings.ImportDir }
    return (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Flash Games')
}

function ConvertFrom-Html([string]$Text) { return [Net.WebUtility]::HtmlDecode((($Text -replace '<[^>]+>', ' ') -replace '\s+', ' ').Trim()) }

function Read-FpSearch([string]$Html) {
    <# The games on a search page, and how many pages there are. #>
    $list = New-Object Collections.ArrayList
    $rx = 'fp-search-result-logo" href="/view\?id=([^"]+)" data-src="([^"]*)"[\s\S]*?fp-search-result-title" href="/view\?id=[^"]+">([^<]*)</a>(?:\s*<span class="fp-search-result-creator">by ([^<]*)</span>)?[\s\S]*?fp-search-result-info">([^<]*)<span class="fp-search-result-tags">([^<]*)</span>'
    foreach ($m in [regex]::Matches($Html, $rx)) {
        $r = New-Object FlashGames.FpResult
        $r.Id = $m.Groups[1].Value
        $r.Logo = [Net.WebUtility]::HtmlDecode($m.Groups[2].Value)
        $r.Title = ConvertFrom-Html $m.Groups[3].Value
        $r.Developer = ConvertFrom-Html $m.Groups[4].Value
        $r.Tags = (ConvertFrom-Html $m.Groups[6].Value) -replace '\s*-\s*Auto-zipped\b', '' -replace '^Auto-zipped$', ''
        foreach ($g in $script:Games) { if ($g.FlashpointId -eq $r.Id) { $r.Have = $true; $r.Status = 'In your library'; break } }
        [void]$list.Add($r)
    }
    $total = 0; $pages = 1
    $mt = [regex]::Match($Html, 'Got <b>(\d+)</b>'); if ($mt.Success) { $total = [int]$mt.Groups[1].Value }
    $mp = [regex]::Match($Html, 'Page \d+ of (\d+)'); if ($mp.Success) { $pages = [int]$mp.Groups[1].Value }
    return [pscustomobject]@{ Results = $list; Total = $total; Pages = $pages }
}

function Read-FpGame([string]$Html) {
    <# A game's details from the archive's player page: Zip, Launch, Legacy, and the entry's fields. #>
    $attr = { param($n) $m = [regex]::Match($Html, "data-$n=""([^""]*)"""); if ($m.Success) { [Net.WebUtility]::HtmlDecode($m.Groups[1].Value) } else { '' } }
    $fields = @{}
    foreach ($m in [regex]::Matches($Html, '<div class="field">([^<]+)</div>\s*<div class="value">([\s\S]*?)</div>\s*</div>')) {
        $k = $m.Groups[1].Value.Trim().TrimEnd(':')
        if (-not $fields.ContainsKey($k)) { $fields[$k] = ConvertFrom-Html (($m.Groups[2].Value -replace '</li>', ', ') -replace ',\s*$', '') }
    }
    $tags = ([string]$fields['Tags']).Trim().TrimEnd(',') -replace ',\s*Auto-zipped\b', ''
    $year = ''
    $yr = [regex]::Match([string]$fields['Release Date'], '\b(19|20)\d\d\b'); if ($yr.Success) { $year = $yr.Value }
    return [pscustomobject]@{
        Zip = (& $attr 'game-zip'); Launch = (& $attr 'launch-command'); Legacy = (& $attr 'legacy-server')
        Title = [string]$fields['Title']; Developer = [string]$fields['Developer']; Tags = $tags; Platform = [string]$fields['Platform']
        Year = $year; Description = [string]$(if ($fields['Original Description']) { $fields['Original Description'] } else { $fields['Notes'] })
    }
}

function Get-SafeName([string]$Name) {
    $n = ($Name -replace '[\\/:*?"<>|]+', ' ' -replace '\s+', ' ').Trim().Trim('.')
    if (-not $n) { $n = 'Game' }
    if ($n.Length -gt 80) { $n = $n.Substring(0, 80).Trim() }
    return $n
}

function Get-LaunchPath([string]$Launch) {
    <# http://www.site.com/games/x.swf?c=1 -> www.site.com\games\x.swf (where the game's file sits in its data). #>
    try {
        $u = [Uri]$Launch
        $p = [Uri]::UnescapeDataString($u.AbsolutePath).TrimStart('/') -replace '/', '\'
        return (Join-Path $u.Host $p)
    } catch { return '' }   # not a launch address: no file
}

function Expand-FpZip([string]$Zip, [string]$Target) {
    <# Unpacks the game's files (content\...) into its own folder, keeping their places so the game finds them. #>
    $root = [IO.Path]::GetFullPath($Target).TrimEnd('\') + '\'
    $z = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        foreach ($e in $z.Entries) {
            if (-not $e.Name -or -not $e.FullName.StartsWith('content/')) { continue }
            $dest = [IO.Path]::GetFullPath((Join-Path $root ($e.FullName.Substring(8) -replace '/', '\')))
            if (-not $dest.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { continue }   # never outside the game's folder
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
        }
    } finally { $z.Dispose() }
}

function Show-FlashpointImport {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1040" Height="800" MinWidth="820" MinHeight="560" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,16,22,16">
    <StackPanel DockPanel.Dock="Top">
      <TextBlock Text="Import from the Flashpoint Archive" FontSize="19" FontWeight="SemiBold"/>
      <TextBlock TextWrapping="Wrap" Foreground="{Soft}" Margin="0,6,0,0" LineHeight="20">Search the Flashpoint Archive, a free, volunteer-run archive of old web games, for Flash games. Tick the ones you want and press Import ticked: each is downloaded from the archive into its own folder, with its picture, and added to your library. The games belong to their makers.</TextBlock>
      <DockPanel Margin="0,14,0,0">
        <Button x:Name="FpGo" DockPanel.Dock="Right" Content="Search" Style="{StaticResource Accent}" Margin="8,0,0,0" MinWidth="96" IsDefault="True"/>
        <Button x:Name="FpClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" IsEnabled="False"/>
        <Grid>
          <TextBox x:Name="FpQuery" Height="36" Padding="30,0,8,0"/>
          <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="{Soft}" VerticalAlignment="Center" Margin="11,0,0,0" IsHitTestVisible="False"/>
          <TextBlock x:Name="FpHint" Text="A game's name, a maker or a kind of game (snake, tower defence, racing...)" Foreground="{Soft}" VerticalAlignment="Center" Margin="31,0,0,0" IsHitTestVisible="False"/>
        </Grid>
      </DockPanel>
      <DockPanel Margin="0,10,0,6">
        <Button x:Name="FpNone" DockPanel.Dock="Right" Content="Untick all" Style="{StaticResource Small}" Margin="6,0,0,0"/>
        <TextBlock x:Name="FpFound" Foreground="{Soft}" VerticalAlignment="Center"/>
      </DockPanel>
    </StackPanel>
    <StackPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
      <DockPanel>
        <Button x:Name="FpChange" DockPanel.Dock="Right" Content="Change..." Style="{StaticResource Small}" Margin="8,0,0,0"/>
        <TextBlock Text="Saves into" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,0,10,0"/>
        <TextBlock x:Name="FpDir" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
      <ProgressBar x:Name="FpBar" Margin="0,12,0,0" Height="6"/>
      <DockPanel Margin="0,10,0,0">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <Button x:Name="FpImport" Content="Import ticked" Style="{StaticResource Accent}" MinWidth="130" IsEnabled="False"/>
          <Button x:Name="FpStop" Content="Stop" MinWidth="80" Visibility="Collapsed"/>
          <Button x:Name="FpClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
        </StackPanel>
        <TextBlock x:Name="FpStatus" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
      </DockPanel>
    </StackPanel>
    <Border Style="{StaticResource Card}" Background="{Field}">
      <Grid>
        <ListBox x:Name="FpList" Background="Transparent" BorderThickness="0" Margin="4" ScrollViewer.HorizontalScrollBarVisibility="Disabled" ScrollViewer.CanContentScroll="False">
          <ListBox.ItemTemplate>
            <DataTemplate>
              <DockPanel>
                <CheckBox DockPanel.Dock="Left" IsChecked="{Binding Ticked, Mode=TwoWay}" IsEnabled="{Binding CanTick}" VerticalAlignment="Center" Margin="2,0,12,0"/>
                <Border DockPanel.Dock="Left" Width="88" Height="66" CornerRadius="5" Background="{Shade}" Margin="0,0,14,0">
                  <Border CornerRadius="5"><Border.Background><ImageBrush ImageSource="{Binding Logo, IsAsync=True}" Stretch="Uniform"/></Border.Background></Border>
                </Border>
                <TextBlock DockPanel.Dock="Right" Text="{Binding Status}" Foreground="{Accent}" VerticalAlignment="Center" Margin="10,0,6,0" MaxWidth="260" TextWrapping="Wrap" TextAlignment="Right"/>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock Text="{Binding Title}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                  <TextBlock Text="{Binding Developer}" Foreground="{Soft}" FontSize="13" TextTrimming="CharacterEllipsis"/>
                  <TextBlock Text="{Binding Tags}" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </DockPanel>
            </DataTemplate>
          </ListBox.ItemTemplate>
        </ListBox>
        <TextBlock x:Name="FpEmpty" Text="Search for Flash games above." Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center" TextWrapping="Wrap" TextAlignment="Center" MaxWidth="520"/>
        <Button x:Name="FpMore" Content="More results" Style="{StaticResource Small}" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,10" Visibility="Collapsed"/>
      </Grid>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = 'Import from the Flashpoint Archive'
    $u = @{}
    foreach ($n in 'FpGo', 'FpClear', 'FpQuery', 'FpHint', 'FpNone', 'FpFound', 'FpChange', 'FpDir', 'FpBar', 'FpImport', 'FpStop', 'FpClose', 'FpStatus', 'FpList', 'FpEmpty', 'FpMore') { $u[$n] = $w.FindName($n) }
    $results = New-Object Collections.ObjectModel.ObservableCollection[FlashGames.FpResult]
    $u.FpList.ItemsSource = $results
    $u.FpDir.Text = Get-ImportDir
    $script:Fp = @{ Ui = $u; Window = $w; Results = $results; Fetch = $null; Phase = 'Idle'; Query = ''; Page = 1; Pages = 1; Queue = (New-Object Collections.Queue)
        Item = $null; Info = $null; Target = ''; Swf = ''; Zip = ''; GameId = ''; Added = 0; Failed = 0; Stop = $false; Maybe = $false }

    $script:Fp.Start = {
        param([string]$Url, [string]$Path)
        $f = New-Object FlashGames.Fetch
        $script:Fp.Fetch = $f
        $f.Start($Url, $Path)
    }
    $script:Fp.Busy = {
        param([bool]$On)
        $s = $script:Fp; $u = $s.Ui
        $u.FpGo.IsEnabled = -not $On; $u.FpMore.IsEnabled = -not $On; $u.FpChange.IsEnabled = -not $On
        $u.FpImport.Visibility = if ($On -and $s.Phase -notin 'Search', 'Idle') { 'Collapsed' } else { 'Visible' }
        $u.FpStop.Visibility = if ($On -and $s.Phase -notin 'Search', 'Idle') { 'Visible' } else { 'Collapsed' }
        $u.FpBar.IsIndeterminate = $On
        if (-not $On) { $u.FpBar.Value = 0 }
    }
    $script:Fp.Status = {
        param([string]$Text, [string]$Tone = 'Ink')
        $script:Fp.Ui.FpStatus.Text = $Text; $script:Fp.Ui.FpStatus.Foreground = Get-Brush $Tone
    }
    $script:Fp.UpdateTicks = {
        $n = @($script:Fp.Results | Where-Object { $_.Ticked -and -not $_.Have }).Count
        $script:Fp.Ui.FpImport.IsEnabled = $n -gt 0 -and $script:Fp.Phase -eq 'Idle'
        $script:Fp.Ui.FpImport.Content = if ($n) { "Import ticked ($n)" } else { 'Import ticked' }
    }
    $script:Fp.Search = {
        param([int]$Page)
        $s = $script:Fp
        $q = $s.Ui.FpQuery.Text.Trim()
        if (-not $q) { & $s.Status 'Type what to look for first.' 'Warn'; return }
        if ($Page -le 1) { $s.Results.Clear(); $s.Query = $q }
        $s.Page = [Math]::Max(1, $Page)
        $s.Phase = 'Search'
        & $s.Busy $true
        & $s.Status "Searching the Flashpoint Archive for ""$($s.Query)""..."
        $e = [Uri]::EscapeDataString($s.Query)
        & $s.Start "$($script:FpSearchUrl)?advanced=true&field=generic&filter=whitelist&value=$e&field=platforms&filter=exactWhitelist&value=Flash&field=library&filter=exactWhitelist&value=arcade&page=$($s.Page)" $null
    }
    $script:Fp.Next = {
        <# The next ticked game: its details first. #>
        $s = $script:Fp
        if ($s.Stop -or -not $s.Queue.Count) {
            $s.Phase = 'Idle'; $s.Item = $null
            & $s.Busy $false
            Update-Types; Update-View
            $msg = "Imported $(Format-Count $s.Added 'game')."
            if ($s.Failed) { $msg += " $(Format-Count $s.Failed 'game') couldn't be imported (see the list)." }
            if ($s.Stop) { $msg = "Stopped. $msg" }
            if ($s.Maybe) { $msg += ' Some get the rest of their files from the archive the first time you play them, so be online then.' }
            & $s.Status $msg $(if ($s.Failed) { 'Warn' } else { 'Good' })
            Set-Status $msg
            & $s.UpdateTicks
            return
        }
        $s.Item = $s.Queue.Dequeue()
        $s.Item.Status = 'Getting its details...'
        $s.Ui.FpList.ScrollIntoView($s.Item)
        & $s.Status "Importing $($s.Item.Title)..."
        $s.Phase = 'Info'
        & $s.Start "$($script:FpGameUrl)$($s.Item.Id)" $null
    }
    $script:Fp.Fail = {
        param([string]$Why)
        $s = $script:Fp
        $s.Item.Status = $Why
        $s.Item.Ticked = $false
        $s.Failed++
        Write-AppLog "Flashpoint import $($s.Item.Id) $($s.Item.Title): $Why"
        if ($s.Zip) { Remove-Item -LiteralPath $s.Zip -Force -ErrorAction SilentlyContinue; $s.Zip = '' }
        & $s.Next
    }
    $script:Fp.Finish = {
        <# The files are in place: add the game to the library. #>
        $s = $script:Fp; $i = $s.Info
        $g = New-Object FlashGames.Game
        $g.Id = $s.GameId
        $g.Path = $s.Swf
        $g.Folder = ''
        $g.Name = if ($i.Title) { $i.Title } else { $s.Item.Title }
        $g.Type = Get-GuessedType "$($i.Tags) $($g.Name)".Replace(',', ' ')
        $g.Developer = $i.Developer; $g.Year = $i.Year; $g.Description = $i.Description
        $g.FlashpointId = $s.Item.Id; $g.LaunchUrl = $i.Launch
        $g.Added = Get-Date
        try { $g.Size = ([IO.FileInfo]$s.Swf).Length } catch { $g.Size = 0 }   # size unknown: shown as 0
        $pic = "$($s.GameId).png"
        if ([IO.File]::Exists((Join-Path $script:PicturesDir $pic)) -and (ConvertTo-Image ([IO.File]::ReadAllBytes((Join-Path $script:PicturesDir $pic))) 32)) { $g.Picture = $pic }
        Update-GameImage $g
        [void]$script:Games.Add($g)
        Save-Library
        $s.Added++
        $s.Item.Have = $true; $s.Item.Ticked = $false
        $others = @(Get-ChildItem -LiteralPath $s.Target -Recurse -File -ErrorAction SilentlyContinue).Count
        if ($s.Legacy) { $s.Item.Status = 'Added (gets the rest of its files from the archive when first played)'; $s.Maybe = $true }
        else { $s.Item.Status = if ($others -gt 1) { "Added (with $($others - 1) more of its files)" } else { 'Added' } }
        Write-AppLog "Imported from Flashpoint: $($g.Name) ($($s.Item.Id)) to $($s.Swf)"
        & $s.Next
    }

    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:Fp.Timer = $timer
    $timer.Add_Tick({
            $s = $script:Fp; $u = $s.Ui; $f = $s.Fetch
            if (-not $f) { return }
            if ($f.State -le 1) {
                if ($s.Phase -eq 'Zip' -and $f.Total -gt 0) {
                    $u.FpBar.IsIndeterminate = $false; $u.FpBar.Value = 100.0 * $f.Got / $f.Total
                    $s.Item.Status = 'Downloading... {0} of {1}' -f (Format-Size $f.Got), (Format-Size $f.Total)
                }
                return
            }
            $s.Fetch = $null
            try {
                if ($f.State -eq 4) { return }
                switch ($s.Phase) {
                    'Search' {
                        $s.Phase = 'Idle'
                        & $s.Busy $false
                        if ($f.State -eq 3) { & $s.Status "The Flashpoint Archive couldn't be searched ($($f.Error)). Check the internet connection and try again." 'Bad'; return }
                        $r = Read-FpSearch $f.Text
                        foreach ($x in $r.Results) { $x.Add_PropertyChanged({ param($o, $e) if ($e.PropertyName -eq 'Ticked') { & $script:Fp.UpdateTicks } }); $s.Results.Add($x) }
                        $s.Pages = $r.Pages
                        $u.FpMore.Visibility = if ($s.Page -lt $s.Pages) { 'Visible' } else { 'Collapsed' }
                        $u.FpEmpty.Visibility = if ($s.Results.Count) { 'Collapsed' } else { 'Visible' }
                        $u.FpEmpty.Text = "No Flash games found for ""$($s.Query)"". Try fewer or other words."
                        $u.FpFound.Text = if ($r.Total) { "$($r.Total) Flash games found, $($s.Results.Count) shown. Tick the ones you want." } else { '' }
                        & $s.Status ''
                        & $s.UpdateTicks
                    }
                    'Info' {
                        if ($f.State -eq 3) { & $s.Fail "Couldn't get its details ($($f.Error))"; return }
                        $i = Read-FpGame $f.Text
                        $s.Info = $i
                        if ($i.Platform -and $i.Platform -notmatch '\bFlash\b') { & $s.Fail "Not a Flash game ($($i.Platform))"; return }
                        $rel = Get-LaunchPath $i.Launch
                        if (-not $rel -or $rel -notmatch '\.swf$') { & $s.Fail "Can't be imported: it doesn't start from a .swf file"; return }
                        $dir = [IO.Path]::GetFullPath((Get-ImportDir))
                        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                        $name = Get-SafeName $(if ($i.Title) { $i.Title } else { $s.Item.Title })
                        $target = Join-Path $dir $name
                        if (Test-Path -LiteralPath $target) { $target = Join-Path $dir "$name ($($s.Item.Id.Substring(0, 8)))" }
                        $s.Target = $target
                        $s.Swf = Join-Path $target $rel
                        $s.GameId = [guid]::NewGuid().ToString('N')
                        $s.Legacy = $false
                        if ($i.Zip) {
                            $s.Zip = Join-Path $script:LocalDir "fp-$($s.Item.Id).zip"
                            if (-not (Test-Path -LiteralPath $script:LocalDir)) { New-Item -ItemType Directory -Path $script:LocalDir -Force | Out-Null }
                            $s.Phase = 'Zip'
                            $s.Item.Status = 'Downloading...'
                            & $s.Start $i.Zip $s.Zip
                        } elseif ($i.Legacy) {
                            # Older entries keep their files on the archive's web server: get the game's own file.
                            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($s.Swf))
                            $s.Legacy = $true
                            $s.Phase = 'File'
                            $s.Item.Status = 'Downloading...'
                            & $s.Start ($i.Legacy.TrimEnd('/') + '/' + ($rel -replace '\\', '/')) $s.Swf
                        } else { & $s.Fail 'The archive has no files for it' }
                    }
                    'Zip' {
                        if ($f.State -eq 3) { & $s.Fail "The download stopped ($($f.Error))"; return }
                        $s.Item.Status = 'Unpacking...'
                        Expand-FpZip $s.Zip $s.Target
                        Remove-Item -LiteralPath $s.Zip -Force -ErrorAction SilentlyContinue; $s.Zip = ''
                        if (-not [IO.File]::Exists($s.Swf)) {
                            # Not where its address says: the only .swf in its files, if there's just one.
                            $all = @(Get-ChildItem -LiteralPath $s.Target -Recurse -Filter '*.swf' -ErrorAction SilentlyContinue)
                            if ($all.Count -eq 1) { $s.Swf = $all[0].FullName } else { & $s.Fail "Its files came, but not the game's .swf file"; return }
                        }
                        $s.Phase = 'Logo'
                        & $s.Start "$($script:FpLogoUrl)$($s.Item.Id.Substring(0, 2))/$($s.Item.Id.Substring(2, 2))/$($s.Item.Id).png" (Join-Path $script:PicturesDir "$($s.GameId).png")
                    }
                    'File' {
                        if ($f.State -eq 3 -or -not [FlashGames.Swf]::IsFlash($s.Swf)) {
                            Remove-Item -LiteralPath $s.Swf -Force -ErrorAction SilentlyContinue
                            & $s.Fail "The archive has no file for it ($(if ($f.Error) { $f.Error } else { 'not a Flash file' }))"; return
                        }
                        $s.Phase = 'Logo'
                        & $s.Start "$($script:FpLogoUrl)$($s.Item.Id.Substring(0, 2))/$($s.Item.Id.Substring(2, 2))/$($s.Item.Id).png" (Join-Path $script:PicturesDir "$($s.GameId).png")
                    }
                    'Logo' {
                        if ($f.State -eq 3) { Remove-Item -LiteralPath (Join-Path $script:PicturesDir "$($s.GameId).png") -Force -ErrorAction SilentlyContinue }   # no picture: the lime tile
                        & $s.Finish
                    }
                }
            } catch {
                Write-AppLog "Flashpoint: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
                if ($s.Item -and $s.Phase -ne 'Search') { & $s.Fail "Something went wrong: $($_.Exception.Message)" }
                else { $s.Phase = 'Idle'; & $s.Busy $false; & $s.Status "Something went wrong: $($_.Exception.Message)" 'Bad' }
            }
        })

    $u.FpQuery.Add_TextChanged({ $has = [bool]$script:Fp.Ui.FpQuery.Text; $script:Fp.Ui.FpHint.Visibility = if ($has) { 'Collapsed' } else { 'Visible' }; $script:Fp.Ui.FpClear.IsEnabled = $has })
    $u.FpQuery.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $script:Fp.Ui.FpQuery.Text) { $e.Handled = $true; $script:Fp.Ui.FpQuery.Clear() } })
    $u.FpClear.Add_Click({ $script:Fp.Ui.FpQuery.Clear(); [void]$script:Fp.Ui.FpQuery.Focus() })
    $u.FpGo.Add_Click({ if ($script:Fp.Phase -eq 'Idle') { & $script:Fp.Search 1 } })
    $u.FpMore.Add_Click({ if ($script:Fp.Phase -eq 'Idle') { & $script:Fp.Search ($script:Fp.Page + 1) } })
    $u.FpNone.Add_Click({ foreach ($r in $script:Fp.Results) { $r.Ticked = $false } })
    $u.FpChange.Add_Click({
            $dlg = New-Object HomeTools.FolderDialog
            $dlg.Description = 'Where should imported games go?'
            $dlg.SelectedPath = Get-ImportDir
            if ($dlg.ShowDialog($script:Fp.Window) -eq 'OK') { $old = Get-ImportDir; $script:Settings.ImportDir = $dlg.SelectedPath; Save-AppSetting; $script:Fp.Ui.FpDir.Text = $dlg.SelectedPath; $m = Move-ImportedGame $old $dlg.SelectedPath $script:Fp.Window; if ($m) { & $script:Fp.Status $m 'Good' } }
        })
    $u.FpImport.Add_Click({
            $s = $script:Fp
            $s.Queue.Clear(); $s.Added = 0; $s.Failed = 0; $s.Stop = $false; $s.Maybe = $false
            foreach ($r in $s.Results) { if ($r.Ticked -and -not $r.Have) { $s.Queue.Enqueue($r); $r.Status = 'Waiting...' } }
            if (-not $s.Queue.Count) { return }
            $s.Phase = 'Starting'
            & $s.Busy $true
            $s.Ui.FpImport.IsEnabled = $false
            & $s.Next
        })
    $u.FpStop.Add_Click({
            $s = $script:Fp
            $s.Stop = $true
            if ($s.Fetch) { $s.Fetch.Cancel(); $s.Fetch = $null }
            foreach ($r in $s.Queue) { $r.Status = '' }
            $s.Queue.Clear()
            if ($s.Item -and -not $s.Item.Have) { $s.Item.Status = 'Stopped'; if ($s.Zip) { Remove-Item -LiteralPath $s.Zip -Force -ErrorAction SilentlyContinue; $s.Zip = '' } }
            & $s.Next
        })
    $u.FpClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $w.Add_Closing({
            param($win, $e)
            $s = $script:Fp
            if ($s.Phase -notin 'Idle', 'Search') {
                if (-not (Show-AppMessage -Owner $s.Window -Text 'Games are still being imported. Stop and close?' -YesText 'Stop and close' -NoText 'Keep going')) { $e.Cancel = $true; return }
                $s.Stop = $true; $s.Queue.Clear()
                if ($s.Fetch) { $s.Fetch.Cancel() }
                if ($s.Zip) { Remove-Item -LiteralPath $s.Zip -Force -ErrorAction SilentlyContinue }
            }
            $s.Timer.Stop()
            Update-Types; Update-View
        })
    $w.Add_ContentRendered({ [void]$script:Fp.Ui.FpQuery.Focus() })
    $timer.Start()
    [void]$w.ShowDialog()
}
#endregion FLASHPOINT

#region SETTINGS
# ---------------------------------------------------------------------------
#  Settings: games folders (straight away), Ruffle, playing options and the look (on Save)
# ---------------------------------------------------------------------------
function Move-ImportedGame([string]$From, [string]$To, [Windows.Window]$Owner) {
    <# Offers to move the games already imported from the Flashpoint Archive into the new import folder.
       Only Flashpoint games inside the old folder; games you added from your own folders are never moved. Returns a message. #>
    if (-not $From -or -not $To) { return '' }
    $from = [IO.Path]::GetFullPath($From).TrimEnd('\'); $to = [IO.Path]::GetFullPath($To).TrimEnd('\')
    if ($from -eq $to) { return '' }
    $groups = @{}
    foreach ($g in $script:Games) {
        if (-not $g.FlashpointId) { continue }
        try { $full = [IO.Path]::GetFullPath($g.Path) } catch { continue }   # a path Windows can't use: that game is left where it is
        if (-not $full.StartsWith("$from\", [StringComparison]::OrdinalIgnoreCase)) { continue }
        $g.Path = $full
        $top = $full.Substring($from.Length + 1).Split('\')[0]
        if (-not $groups.ContainsKey($top)) { $groups[$top] = New-Object Collections.ArrayList }
        [void]$groups[$top].Add($g)
    }
    if (-not $groups.Count) { return '' }
    $n = ($groups.Values | ForEach-Object { $_.Count } | Measure-Object -Sum).Sum
    if (-not (Show-AppMessage -Owner $Owner -Text "Move the $(Format-Count $n 'game') already imported to the new folder?`n`nFrom: $from`nTo: $to`n`nIf you don't, they stay where they are and still play." -YesText 'Move them' -NoText 'Leave them')) { return '' }
    Stop-GameServer
    if ($script:Servers.Count) { return 'Games weren''t moved: close the game that''s playing first, then change the folder again.' }
    Add-Type -AssemblyName Microsoft.VisualBasic
    $moved = 0; $bad = New-Object Collections.ArrayList
    if (-not (Test-Path -LiteralPath $to)) { New-Item -ItemType Directory -Path $to -Force | Out-Null }
    foreach ($top in $groups.Keys) {
        $src = Join-Path $from $top; $dst = Join-Path $to $top
        if (Test-Path -LiteralPath $dst) { [void]$bad.Add("$top (there's already a folder with that name)"); continue }
        try {
            [Microsoft.VisualBasic.FileIO.FileSystem]::MoveDirectory($src, $dst)   # also works between drives
            foreach ($g in $groups[$top]) { $g.Path = $dst + $g.Path.Substring($src.Length); $moved++ }
            Write-AppLog "Moved imported games folder $src to $dst"
        } catch {
            [void]$bad.Add("$top ($($_.Exception.Message))")
            Write-AppLog "Move $src to $dst failed: $($_.Exception.Message)"
        }
    }
    Save-Library
    Update-View
    $msg = "Moved $(Format-Count $moved 'game')."
    if ($bad.Count) { [void](Show-AppMessage -Owner $Owner -Text "These couldn't be moved and are still in the old folder (they still play):`n`n$($bad -join "`n")") ; $msg += " $($bad.Count) couldn't be moved." }
    return $msg
}

function Show-Settings {    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1040" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="24,10,24,18">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="32"/><ColumnDefinition Width="400"/></Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock Text="Games folders" Style="{StaticResource Section}"/>
        <TextBlock TextWrapping="Wrap" Foreground="{Soft}" FontSize="13">Every .swf file in these folders (and the folders inside them) is in your library. Changes here count straight away. Removing a folder takes its games out of the library; the files aren't touched.</TextBlock>
        <Border Style="{StaticResource Card}" Margin="0,10,0,0" Height="170" Background="{Field}">
          <Grid>
            <ListBox x:Name="SetFolders" Background="Transparent" BorderThickness="0" Margin="4" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
            <TextBlock x:Name="SetNoFolders" Text="No games folders yet." Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
        </Border>
        <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
          <Button x:Name="SetAddFolder" Content="Add folder..." Style="{StaticResource Small}"/>
          <Button x:Name="SetRemoveFolder" Content="Remove folder" Style="{StaticResource Small}" IsEnabled="False"/>
          <Button x:Name="SetRescan" Content="Rescan now" Style="{StaticResource Small}"/>
        </StackPanel>
        <TextBlock Text="Ruffle" Style="{StaticResource Section}"/>
        <TextBlock x:Name="SetRuffleNow" TextWrapping="Wrap"/>
        <DockPanel Margin="0,10,0,0">
          <Button x:Name="SetBrowse" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}" Margin="8,0,0,0"/>
          <Button x:Name="SetClearRuffle" DockPanel.Dock="Right" Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Forget this ruffle.exe and look for one again" Padding="8,4">
            <TextBlock Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
          </Button>
          <TextBox x:Name="SetRufflePath" Height="32" IsReadOnly="True"/>
        </DockPanel>
        <TextBlock x:Name="SetRuffleHint" Text="Empty: the app's own copy, or one it finds on this PC." Foreground="{Soft}" FontSize="12" Margin="0,4,0,0"/>
        <Button x:Name="SetGetRuffle" Content="Get or update Ruffle..." Style="{StaticResource Small}" HorizontalAlignment="Left" Margin="0,10,0,0"/>
        <TextBlock Text="Games from the Flashpoint Archive" Style="{StaticResource Section}"/>
        <TextBlock TextWrapping="Wrap" Foreground="{Soft}" FontSize="13">Games you import are saved here, each in its own folder. Change it, press Save, and you're asked whether to move the games already imported.</TextBlock>
        <DockPanel Margin="0,10,0,0">
          <Button x:Name="SetImportOpen" DockPanel.Dock="Right" Content="Open" Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Open this folder"/>
          <Button x:Name="SetImportChange" DockPanel.Dock="Right" Content="Change..." Style="{StaticResource Small}" Margin="8,0,0,0"/>
          <Button x:Name="SetImportReset" DockPanel.Dock="Right" Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Go back to Documents\Flash Games" Padding="8,4">
            <TextBlock Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
          </Button>
          <TextBox x:Name="SetImportDir" Height="32" IsReadOnly="True"/>
        </DockPanel>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="Playing" Style="{StaticResource Section}"/>
        <CheckBox x:Name="SetFull" Content="Start games full screen" Margin="0,4,0,0"/>
        <CheckBox x:Name="SetNoMenu" Content="Hide Ruffle's menu bar" Margin="0,10,0,0"/>
        <TextBlock Text="How the game fills the window" Foreground="{Soft}" FontSize="13" Margin="0,14,0,4"/>
        <ComboBox x:Name="SetScale"/>
        <TextBlock Text="Quality" Foreground="{Soft}" FontSize="13" Margin="0,12,0,4"/>
        <ComboBox x:Name="SetQuality"/>
        <DockPanel Margin="0,14,0,0">
          <TextBlock x:Name="SetVolumeText" DockPanel.Dock="Right" Width="44" TextAlignment="Right"/>
          <TextBlock Text="Volume" Foreground="{Soft}" FontSize="13" Width="60" VerticalAlignment="Center"/>
          <Slider x:Name="SetVolume" Minimum="0" Maximum="100" SmallChange="5" LargeChange="10" VerticalAlignment="Center"/>
        </DockPanel>
        <TextBlock x:Name="SetOptionsNote" TextWrapping="Wrap" Foreground="{Soft}" FontSize="12" Margin="0,8,0,0"/>
        <TextBlock Text="Look" Style="{StaticResource Section}"/>
        <RadioButton x:Name="SetLight" Content="Light" GroupName="Look" Margin="0,2,0,0"/>
        <RadioButton x:Name="SetDark" Content="Dark" GroupName="Look"/>
        <RadioButton x:Name="SetSystem" Content="The same as Windows" GroupName="Look"/>
        <TextBlock Text="The look is used the next time the app starts." Foreground="{Soft}" FontSize="12" Margin="0,8,0,0"/>
      </StackPanel>
    </Grid>
    <DockPanel Margin="0,22,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="SetSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="SetClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="SetMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = "$script:AppName Settings"
    $s = @{ Window = $w }
    foreach ($n in 'SetFolders', 'SetNoFolders', 'SetAddFolder', 'SetRemoveFolder', 'SetRescan', 'SetRuffleNow', 'SetBrowse', 'SetClearRuffle', 'SetRufflePath', 'SetRuffleHint', 'SetGetRuffle', 'SetImportDir', 'SetImportChange', 'SetImportOpen', 'SetImportReset',
        'SetFull', 'SetNoMenu', 'SetScale', 'SetQuality', 'SetVolume', 'SetVolumeText', 'SetOptionsNote', 'SetLight', 'SetDark', 'SetSystem', 'SetSave', 'SetClose', 'SetMessage') { $s[$n] = $w.FindName($n) }
    $script:SetUi = $s
    $script:SetRuffle = [string]$script:Settings.RufflePath
    $script:SetImport = [string]$script:Settings.ImportDir
    $script:SetShowImport = {
        $u = $script:SetUi
        $u.SetImportDir.Text = if ($script:SetImport) { $script:SetImport } else { Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Flash Games' }
        $u.SetImportReset.Visibility = if ($script:SetImport) { 'Visible' } else { 'Collapsed' }
    }
    & $script:SetShowImport

    $script:ScaleChoices = [ordered]@{ '' = "The game's own (usually fit, keeping its shape)"; 'show-all' = 'Fit, keeping its shape'; 'exact-fit' = 'Stretch to fill'; 'no-border' = 'Fill, cutting off the edges'; 'no-scale' = "Don't scale" }
    $script:QualityChoices = [ordered]@{ '' = "The game's own"; 'low' = 'Low'; 'medium' = 'Medium'; 'high' = 'High'; 'best' = 'Best' }
    foreach ($k in $script:ScaleChoices.Keys) { $i = New-Object Windows.Controls.ComboBoxItem; $i.Content = $script:ScaleChoices[$k]; $i.Tag = $k; [void]$s.SetScale.Items.Add($i); if ($k -eq $script:Settings.Scale) { $s.SetScale.SelectedItem = $i } }
    foreach ($k in $script:QualityChoices.Keys) { $i = New-Object Windows.Controls.ComboBoxItem; $i.Content = $script:QualityChoices[$k]; $i.Tag = $k; [void]$s.SetQuality.Items.Add($i); if ($k -eq $script:Settings.Quality) { $s.SetQuality.SelectedItem = $i } }
    if ($s.SetScale.SelectedIndex -lt 0) { $s.SetScale.SelectedIndex = 0 }
    if ($s.SetQuality.SelectedIndex -lt 0) { $s.SetQuality.SelectedIndex = 0 }
    $s.SetFull.IsChecked = $script:Settings.Fullscreen
    $s.SetNoMenu.IsChecked = $script:Settings.NoMenu
    $s.SetVolume.Value = $script:Settings.Volume
    $s.SetVolumeText.Text = "$($script:Settings.Volume)%"
    $s.SetVolume.Add_ValueChanged({ $script:SetUi.SetVolumeText.Text = "$([int]$script:SetUi.SetVolume.Value)%" })
    switch ($script:Settings.Look) { 'Light' { $s.SetLight.IsChecked = $true } 'Dark' { $s.SetDark.IsChecked = $true } default { $s.SetSystem.IsChecked = $true } }

    $refreshFolders = {
        $u = $script:SetUi
        $u.SetFolders.Items.Clear()
        foreach ($f in @($script:Settings.Folders)) {
            $n = @($script:Games | Where-Object { $_.Folder -eq $f }).Count
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Text = "$f   $script:Dot  $(Format-Count $n 'game')"
            if (-not [IO.Directory]::Exists($f)) { $tb.Text += "  $script:Dot  not there now"; $tb.Foreground = Get-Brush 'Warn' }
            $tb.Tag = $f; $tb.TextTrimming = 'CharacterEllipsis'; $tb.ToolTip = $f
            [void]$u.SetFolders.Items.Add($tb)
        }
        $u.SetNoFolders.Visibility = if ($u.SetFolders.Items.Count) { 'Collapsed' } else { 'Visible' }
        $u.SetRemoveFolder.IsEnabled = $null -ne $u.SetFolders.SelectedItem
    }
    $refreshRuffle = {
        $u = $script:SetUi
        $u.SetRufflePath.Text = $script:SetRuffle
        $u.SetClearRuffle.Visibility = if ($script:SetRuffle) { 'Visible' } else { 'Collapsed' }
        $i = Get-RuffleInfo
        if ($i) {
            $u.SetRuffleNow.Text = "In use: Ruffle $($i.Version)" + $(if ($i.Own) { " (the app's own copy)" } else { " at $($i.Path)" })
            $u.SetRuffleNow.Foreground = Get-Brush 'Ink'
            $missing = @('--fullscreen', '--no-gui', '--scale', '--quality', '--volume' | Where-Object { -not (Test-RuffleOption $_) })
            $u.SetOptionsNote.Text = if ($missing.Count) { "This Ruffle hasn't got $($missing -join ', '), so those are left out. Updating Ruffle may add them." } else { 'The Ruffle in use has all of these.' }
        } else {
            $u.SetRuffleNow.Text = 'Ruffle not found. Get it, or browse to your ruffle.exe.'
            $u.SetRuffleNow.Foreground = Get-Brush 'Warn'
            $u.SetOptionsNote.Text = 'Options the Ruffle in use hasn''t got are left out.'
        }
    }
    $script:SetRefreshFolders = $refreshFolders
    $script:SetRefreshRuffle = $refreshRuffle
    & $refreshFolders; & $refreshRuffle

    $s.SetFolders.Add_SelectionChanged({ $script:SetUi.SetRemoveFolder.IsEnabled = $null -ne $script:SetUi.SetFolders.SelectedItem })
    $s.SetAddFolder.Add_Click({ Invoke-Safely { Add-GamesFolder $script:SetUi.Window; & $script:SetRefreshFolders; $script:SetUi.SetMessage.Text = '' } })
    $s.SetRemoveFolder.Add_Click({
            Invoke-Safely {
                $it = $script:SetUi.SetFolders.SelectedItem
                if ($it -and (Remove-GamesFolder ([string]$it.Tag) $script:SetUi.Window)) { & $script:SetRefreshFolders }
            }
        })
    $s.SetRescan.Add_Click({
            Invoke-Safely {
                $n = Invoke-Scan
                Update-View; Update-Types; & $script:SetRefreshFolders
                $script:SetUi.SetMessage.Text = if ($n) { "Found $(Format-Count $n 'new game')." } else { 'No new games found.' }
                $script:SetUi.SetMessage.Foreground = Get-Brush 'Good'
            }
        })
    $s.SetBrowse.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Where is ruffle.exe?'
            $dlg.Filter = 'Ruffle (ruffle.exe)|ruffle.exe|Programs (*.exe)|*.exe'
            if ($dlg.ShowDialog($script:SetUi.Window)) { $script:SetRuffle = $dlg.FileName; $script:SetUi.SetRufflePath.Text = $dlg.FileName; $script:SetUi.SetClearRuffle.Visibility = 'Visible'; $script:SetUi.SetMessage.Text = 'Press Save to use it.'; $script:SetUi.SetMessage.Foreground = Get-Brush 'Soft' }
        })
    $s.SetClearRuffle.Add_Click({ $script:SetRuffle = ''; $script:SetUi.SetRufflePath.Text = ''; $script:SetUi.SetClearRuffle.Visibility = 'Collapsed'; $script:SetUi.SetMessage.Text = 'Press Save to look for Ruffle again.'; $script:SetUi.SetMessage.Foreground = Get-Brush 'Soft' })
    $s.SetGetRuffle.Add_Click({
            Invoke-Safely {
                if (Show-GetRuffle $script:SetUi.Window) { $script:SetRuffle = [string]$script:Settings.RufflePath }
                & $script:SetRefreshRuffle
            }
        })
    $s.SetSave.Add_Click({
            Invoke-Safely {
                $u = $script:SetUi
                $script:Settings.RufflePath = $script:SetRuffle
                $oldImport = Get-ImportDir
                $script:Settings.ImportDir = $script:SetImport
                $movedText = Move-ImportedGame $oldImport (Get-ImportDir) $u.Window
                $script:Settings.Fullscreen = [bool]$u.SetFull.IsChecked
                $script:Settings.NoMenu = [bool]$u.SetNoMenu.IsChecked
                $script:Settings.Scale = [string]$u.SetScale.SelectedItem.Tag
                $script:Settings.Quality = [string]$u.SetQuality.SelectedItem.Tag
                $script:Settings.Volume = [int]$u.SetVolume.Value
                $look = if ($u.SetLight.IsChecked) { 'Light' } elseif ($u.SetDark.IsChecked) { 'Dark' } else { 'System' }
                $lookChanged = $look -ne $script:Settings.Look
                $script:Settings.Look = $look
                Save-AppSetting
                $script:RuffleInfo = $null
                Update-RuffleStatus
                & $script:SetRefreshRuffle
                $u.SetMessage.Text = if ($lookChanged) { 'Saved. The new look is used the next time the app starts.' } else { 'Saved.' }
                if ($movedText) { $u.SetMessage.Text += ' ' + $movedText }
                $u.SetMessage.Foreground = Get-Brush 'Good'
            }
        })
    $s.SetImportChange.Add_Click({
            $dlg = New-Object HomeTools.FolderDialog
            $dlg.Description = 'Where should games from the Flashpoint Archive go?'
            $dlg.SelectedPath = $script:SetUi.SetImportDir.Text
            if ($dlg.ShowDialog($script:SetUi.Window) -eq 'OK') { $script:SetImport = $dlg.SelectedPath; & $script:SetShowImport; $script:SetUi.SetMessage.Text = 'Press Save to use it.'; $script:SetUi.SetMessage.Foreground = Get-Brush 'Soft' }
        })
    $s.SetImportReset.Add_Click({ $script:SetImport = ''; & $script:SetShowImport; $script:SetUi.SetMessage.Text = 'Press Save to use Documents\Flash Games.'; $script:SetUi.SetMessage.Foreground = Get-Brush 'Soft' })
    $s.SetImportOpen.Add_Click({
            $d = $script:SetUi.SetImportDir.Text
            if ([IO.Directory]::Exists($d)) { Start-Process explorer.exe -ArgumentList "`"$d`"" }
            else { $script:SetUi.SetMessage.Text = 'That folder isn''t there yet: it''s made when you import your first game.'; $script:SetUi.SetMessage.Foreground = Get-Brush 'Soft' }
        })
    $s.SetClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion SETTINGS

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1500" Height="1000" MinWidth="1150" MinHeight="760" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="TabButton" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="14"/><Setter Property="Margin" Value="0,0,4,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="8" Padding="16,8">
          <StackPanel Orientation="Horizontal">
            <TextBlock x:Name="G" Text="{TemplateBinding Tag}" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,1,8,0"/>
            <ContentPresenter VerticalAlignment="Center"/>
          </StackPanel>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontWeight" Value="SemiBold"/>
            <Setter TargetName="G" Property="Foreground" Value="{Accent}"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="TileItem" TargetType="ListBoxItem">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,0,6,6"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="2" CornerRadius="10" Padding="8"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Lime}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <LinearGradientBrush x:Key="LimeTile" StartPoint="0,0" EndPoint="1,1"><GradientStop Color="{LimeTop}" Offset="0"/><GradientStop Color="{Lime}" Offset="1"/></LinearGradientBrush>
    <DataTemplate x:Key="GameTile">
      <StackPanel Width="190">
        <Grid Width="190" Height="142">
          <Border CornerRadius="7" Background="{StaticResource LimeTile}">
            <Grid>
              <Ellipse Width="62" Height="62" Fill="#2EFFFFFF"/>
              <Path Data="M0,0 L24,14 L0,28 Z" Fill="White" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="7,0,0,0"/>
            </Grid>
          </Border>
          <Border x:Name="Pic" CornerRadius="7" Visibility="Collapsed" Background="{Shade}">
            <Border CornerRadius="7"><Border.Background><ImageBrush ImageSource="{Binding Image}" Stretch="Uniform"/></Border.Background></Border>
          </Border>
          <Border x:Name="Star" Visibility="Collapsed" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="6" Width="26" Height="26" CornerRadius="13" Background="#A6000000">
            <TextBlock Text="&#xE735;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="#FFD54F" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <Border x:Name="Gone" Visibility="Collapsed" VerticalAlignment="Bottom" Margin="6" Padding="8,3" CornerRadius="5" Background="#C0000000" HorizontalAlignment="Left">
            <TextBlock Text="File missing" Foreground="White" FontSize="12"/>
          </Border>
        </Grid>
        <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextAlignment="Center" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="40" Margin="2,8,2,0"/>
        <TextBlock Text="{Binding Type}" Foreground="{Soft}" FontSize="12.5" TextAlignment="Center" Margin="0,1,0,0"/>
      </StackPanel>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding HasImage}" Value="True"><Setter TargetName="Pic" Property="Visibility" Value="Visible"/></DataTrigger>
        <DataTrigger Binding="{Binding Favourite}" Value="True"><Setter TargetName="Star" Property="Visibility" Value="Visible"/></DataTrigger>
        <DataTrigger Binding="{Binding Missing}" Value="True"><Setter TargetName="Gone" Property="Visibility" Value="Visible"/><Setter Property="Opacity" Value="0.5"/></DataTrigger>
      </DataTemplate.Triggers>
    </DataTemplate>
  </Window.Resources>
  <DockPanel>
    <!-- Top bar: the app, its tabs and the buttons -->
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,10">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnAdd" ToolTip="Add a folder of games or game files">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,8,0"/><TextBlock Text="Add..."/></StackPanel>
          </Button>
          <Button x:Name="BtnPlay" Style="{StaticResource Accent}" MinWidth="110" ToolTip="Play the game picked (Enter)">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,8,0"/><TextBlock Text="Play"/></StackPanel>
          </Button>
          <Button x:Name="BtnSettings" ToolTip="Games folders, Ruffle, playing options and the look">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE713;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,8,0"/><TextBlock Text="Settings"/></StackPanel>
          </Button>
          <Button x:Name="BtnHelp" Content="Help" ToolTip="How it works (F1)"/>
          <Button x:Name="BtnAbout" Content="About" Margin="0"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <TextBlock Text="Flash Games Player" FontSize="19" FontWeight="SemiBold" VerticalAlignment="Center" Margin="0,0,28,0"/>
          <RadioButton x:Name="TabAll" Style="{StaticResource TabButton}" Content="All games" Tag="&#xE7FC;" GroupName="Tabs"/>
          <RadioButton x:Name="TabFav" Style="{StaticResource TabButton}" Content="Favourites" Tag="&#xE734;" GroupName="Tabs"/>
          <RadioButton x:Name="TabRecent" Style="{StaticResource TabButton}" Content="Recent" Tag="&#xE81C;" GroupName="Tabs"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- Status bar -->
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,7">
      <DockPanel>
        <TextBlock x:Name="TxtKeys" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12.5" VerticalAlignment="Center"
                   Text="Enter: play   F2: rename   Del: remove   Ctrl+F: search   F1: help"/>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock x:Name="TxtCount" FontSize="12.5" VerticalAlignment="Center"/>
          <TextBlock Text="|" Foreground="{Line}" Margin="12,0" VerticalAlignment="Center"/>
          <Ellipse x:Name="DotRuffle" Width="9" Height="9" Margin="0,1,7,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="TxtRuffle" FontSize="12.5" VerticalAlignment="Center"/>
          <Button x:Name="BtnGetRuffle" Content="Get Ruffle" Style="{StaticResource SmallAccent}" Margin="10,0,0,0" Padding="10,2" FontSize="12.5" Visibility="Collapsed"/>
          <TextBlock Text="|" Foreground="{Line}" Margin="12,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="TxtStatus" FontSize="12.5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" MaxWidth="640"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- The game picked -->
    <Border x:Name="Details" DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="22,14" Height="222">
      <Grid>
        <TextBlock x:Name="TxtNoPick" Text="Pick a game to see its details here." Foreground="{Soft}" VerticalAlignment="Center" HorizontalAlignment="Center" FontSize="15"/>
        <Grid x:Name="DetailsBody" Visibility="Collapsed">
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <ContentControl x:Name="DetPic" ContentTemplate="{StaticResource GameTile}" Width="190" Height="142" VerticalAlignment="Top" ClipToBounds="True" Margin="0,4,26,0"/>
          <StackPanel Grid.Column="1">
            <DockPanel>
              <Button x:Name="BtnStar" DockPanel.Dock="Right" Style="{StaticResource Round}" Margin="8,0,0,0" ToolTip="Favourite (a star)">
                <TextBlock x:Name="TxtStar" Text="&#xE734;" FontFamily="Segoe MDL2 Assets" FontSize="18"/>
              </Button>
              <TextBox x:Name="TxtName" Height="40" FontSize="18" FontWeight="SemiBold" ToolTip="The game's name: type a new one and press Enter"/>
            </DockPanel>
            <Grid Margin="0,12,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="110"/><ColumnDefinition Width="*"/><ColumnDefinition Width="110"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid.RowDefinitions><RowDefinition Height="38"/><RowDefinition Height="28"/><RowDefinition Height="28"/><RowDefinition Height="28"/></Grid.RowDefinitions>
              <TextBlock Text="Type" Foreground="{Soft}" VerticalAlignment="Center"/>
              <ComboBox x:Name="CmbType" Grid.Column="1" Width="220" HorizontalAlignment="Left"/>
              <TextBlock Grid.Column="2" Text="Played" Foreground="{Soft}" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtPlays" Grid.Column="3" Text="{Binding PlaysText}" VerticalAlignment="Center"/>
              <TextBlock Grid.Row="1" Text="File" Foreground="{Soft}" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtFile" Grid.Row="1" Grid.Column="1" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
              <TextBlock Grid.Row="1" Grid.Column="2" Text="Last played" Foreground="{Soft}" VerticalAlignment="Center"/>
              <TextBlock Grid.Row="1" Grid.Column="3" Text="{Binding LastPlayedText}" VerticalAlignment="Center"/>
              <TextBlock Grid.Row="2" Text="The file says" Foreground="{Soft}" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtSwf" Grid.Row="2" Grid.Column="1" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
              <TextBlock Grid.Row="2" Grid.Column="2" Text="Folder" Foreground="{Soft}" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtFolder" Grid.Row="2" Grid.Column="3" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{Soft}"/>
              <TextBlock Grid.Row="3" Text="Made by" Foreground="{Soft}" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtMadeBy" Grid.Row="3" Grid.Column="1" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
              <TextBlock Grid.Row="3" Grid.Column="2" Text="From" Foreground="{Soft}" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtFromPlain" Grid.Row="3" Grid.Column="3" VerticalAlignment="Center" Text="Your own file" Foreground="{Soft}"/>
              <TextBlock Grid.Row="3" Grid.Column="3" VerticalAlignment="Center"><Hyperlink x:Name="LnkFrom" Foreground="{Accent}" ToolTip="Open its page on the Flashpoint Archive website"><Run x:Name="RunFrom"/></Hyperlink></TextBlock>
            </Grid>
          </StackPanel>
          <StackPanel Grid.Column="2" Margin="26,0,0,0" Width="170">
            <Button x:Name="BtnPlay2" Style="{StaticResource Accent}" Margin="0,0,0,8" Padding="14,9">
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,8,0"/><TextBlock Text="Play"/></StackPanel>
            </Button>
            <Button x:Name="BtnPicture" Content="Set picture..." Style="{StaticResource Small}" Margin="0,0,0,6"/>
            <Button x:Name="BtnNoPicture" Content="Remove picture" Style="{StaticResource Small}" Margin="0,0,0,6"/>
            <Button x:Name="BtnFolder" Content="Open folder" Style="{StaticResource Small}" Margin="0,0,0,6"/>
            <Button x:Name="BtnRemove" Content="Remove from library" Style="{StaticResource Small}" Margin="0"/>
          </StackPanel>
        </Grid>
      </Grid>
    </Border>

    <!-- Left: search and types -->
    <Border DockPanel.Dock="Left" Width="262" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,1,0" Padding="16,16,10,16">
      <DockPanel>
        <DockPanel DockPanel.Dock="Top">
          <Button x:Name="BtnClearSearch" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" IsEnabled="False" ToolTip="Empty the search box (Esc)"/>
          <Grid>
            <TextBox x:Name="TxtSearch" Height="34" Padding="30,0,8,0"/>
            <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="{Soft}" VerticalAlignment="Center" Margin="11,0,0,0" IsHitTestVisible="False"/>
            <TextBlock x:Name="TxtSearchHint" Text="Search games" Foreground="{Soft}" VerticalAlignment="Center" Margin="31,0,0,0" IsHitTestVisible="False"/>
          </Grid>
        </DockPanel>
        <TextBlock DockPanel.Dock="Top" Text="Type" Style="{StaticResource Section}" Margin="2,22,0,6"/>
        <ListBox x:Name="LstTypes" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemTemplate>
            <DataTemplate>
              <DockPanel>
                <TextBlock DockPanel.Dock="Right" Text="{Binding Count}" Foreground="{Soft}" Margin="8,0,4,0"/>
                <TextBlock Text="{Binding Label}" TextTrimming="CharacterEllipsis"/>
              </DockPanel>
            </DataTemplate>
          </ListBox.ItemTemplate>
        </ListBox>
      </DockPanel>
    </Border>

    <!-- The games -->
    <DockPanel Margin="20,14,8,6">
      <DockPanel DockPanel.Dock="Top" Margin="0,0,12,10">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <TextBlock Text="Sort" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <ComboBox x:Name="CmbSort" Width="180"/>
        </StackPanel>
        <TextBlock x:Name="TxtShowing" FontSize="17" FontWeight="SemiBold" VerticalAlignment="Center"/>
      </DockPanel>
      <Grid>
        <ListBox x:Name="LstGames" Background="Transparent" BorderThickness="0" ItemTemplate="{StaticResource GameTile}" ItemContainerStyle="{StaticResource TileItem}"
                 ScrollViewer.HorizontalScrollBarVisibility="Disabled" SelectionMode="Single">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
        </ListBox>
        <StackPanel x:Name="PnlEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="560" Visibility="Collapsed">
          <Border Width="96" Height="96" CornerRadius="20" Background="{StaticResource LimeTile}" HorizontalAlignment="Center">
            <Path Data="M0,0 L30,18 L0,36 Z" Fill="White" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="8,0,0,0"/>
          </Border>
          <TextBlock Text="Your library is empty" FontSize="22" FontWeight="SemiBold" HorizontalAlignment="Center" Margin="0,20,0,0"/>
          <TextBlock TextWrapping="Wrap" TextAlignment="Center" Foreground="{Soft}" Margin="0,10,0,0" LineHeight="21">Add a folder that holds your Flash games (.swf files), and every game in it (and in the folders inside it) comes in, or pick game files one by one. Nothing is chosen for you.</TextBlock>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,20,0,0">
            <Button x:Name="BtnEmptyFolder" Content="Add a folder of games..." Style="{StaticResource Accent}"/>
            <Button x:Name="BtnEmptyFiles" Content="Add game files..."/>
            <Button x:Name="BtnEmptyFp" Content="Import from Flashpoint..." Margin="0"/>
          </StackPanel>
          <TextBlock TextWrapping="Wrap" TextAlignment="Center" Foreground="{Soft}" Margin="0,22,0,0">No games yet? Import them from the <Hyperlink x:Name="LnkFlashpoint" Foreground="{Accent}">Flashpoint Archive</Hyperlink>, a free archive of old web games.</TextBlock>
        </StackPanel>
        <TextBlock x:Name="TxtNoMatch" Visibility="Collapsed" Foreground="{Soft}" FontSize="15" HorizontalAlignment="Center" VerticalAlignment="Center" TextWrapping="Wrap" TextAlignment="Center" MaxWidth="520"/>
      </Grid>
    </DockPanel>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Ink') {
    if (-not $script:UI) { return }
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.ToolTip = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        Set-Status "Something went wrong: $($_.Exception.Message)" 'Bad'
    }
}

function Test-ShowGame([FlashGames.Game]$G, [switch]$AnyType) {
    <# Is this game in the tab, the type picked and the search? #>
    switch ($script:Settings.Tab) {
        'Fav' { if (-not $G.Favourite) { return $false } }
        'Recent' { if ($G.LastPlayed -eq [datetime]::MinValue) { return $false } }
    }
    if (-not $AnyType -and $script:TypeFilter -and $G.Type -ne $script:TypeFilter) { return $false }
    $q = $script:SearchText
    if ($q) {
        if ($G.Name.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -lt 0 -and $G.FileName.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false }
    }
    return $true
}

function Update-View {
    <# Filters and sorts the tiles, and the words above and below them. #>
    $v = $script:View
    $v.SortDescriptions.Clear()
    if ($script:Settings.Tab -eq 'Recent') { $v.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'LastPlayed', 'Descending')) }
    else {
        switch ($script:Settings.Sort) {
            'Plays' { $v.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Plays', 'Descending')) }
            'Added' { $v.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Added', 'Descending')) }
        }
    }
    $v.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Name', 'Ascending'))
    $v.Refresh()
    $shown = $script:UI.LstGames.Items.Count
    $all = $script:Games.Count
    $tabName = switch ($script:Settings.Tab) { 'Fav' { 'Favourites' } 'Recent' { 'Recent' } default { 'All games' } }
    $script:UI.TxtShowing.Text = if ($script:TypeFilter) { "$tabName $script:Dot $($script:TypeFilter) $script:Dot $shown" } else { "$tabName $script:Dot $shown" }
    $script:UI.TxtCount.Text = if ($all -eq 1) { '1 game in the library' } else { "$all games in the library" }
    $script:UI.PnlEmpty.Visibility = if ($all -eq 0) { 'Visible' } else { 'Collapsed' }
    $script:UI.CmbSort.IsEnabled = $script:Settings.Tab -ne 'Recent'
    if ($all -gt 0 -and $shown -eq 0) {
        $script:UI.TxtNoMatch.Text = if ($script:SearchText) { "No games match ""$($script:SearchText)"" here." }
        elseif ($script:Settings.Tab -eq 'Fav') { 'No favourites yet. Give a game a star (the star by its name, or right-click it) to keep it here.' }
        elseif ($script:Settings.Tab -eq 'Recent') { 'Nothing played yet. The games you play show here, last played first.' }
        else { 'No games of this type.' }
        $script:UI.TxtNoMatch.Visibility = 'Visible'
    } else { $script:UI.TxtNoMatch.Visibility = 'Collapsed' }
    Update-Details
}

function Update-Types {
    <# The Type list on the left, with how many games of each type are in the tab and search. #>
    $lst = $script:UI.LstTypes
    $script:UpdatingTypes = $true
    try {
        $rows = New-Object Collections.ArrayList
        $inTab = @($script:Games | Where-Object { Test-ShowGame $_ -AnyType })
        [void]$rows.Add([pscustomobject]@{ Key = ''; Label = 'All'; Count = $inTab.Count })
        foreach ($t in $script:Types) { [void]$rows.Add([pscustomobject]@{ Key = $t; Label = $t; Count = @($inTab | Where-Object { $_.Type -eq $t }).Count }) }
        # Types from an older library that aren't in the list any more still show, so their games can be found.
        foreach ($t in @($script:Games | ForEach-Object { $_.Type } | Sort-Object -Unique)) { if ($script:Types -notcontains $t) { [void]$rows.Add([pscustomobject]@{ Key = $t; Label = $t; Count = @($inTab | Where-Object { $_.Type -eq $t }).Count }) } }
        $lst.ItemsSource = $rows
        $lst.SelectedItem = $rows | Where-Object { $_.Key -eq [string]$script:TypeFilter } | Select-Object -First 1
        if (-not $lst.SelectedItem) { $script:TypeFilter = ''; $lst.SelectedIndex = 0 }
    } finally { $script:UpdatingTypes = $false }
}

function Get-PickedGame { return ($script:UI.LstGames.SelectedItem -as [FlashGames.Game]) }

function Select-Game([FlashGames.Game]$Game) {
    $script:UI.LstGames.SelectedItem = $Game
    if ($script:UI.LstGames.SelectedItem) { $script:UI.LstGames.ScrollIntoView($Game) }
}

function Update-Details {
    $u = $script:UI
    $g = Get-PickedGame
    $u.Details.DataContext = $g
    if (-not $g) { $u.DetailsBody.Visibility = 'Collapsed'; $u.TxtNoPick.Visibility = 'Visible'; $u.BtnPlay.IsEnabled = $false; return }
    $u.DetailsBody.Visibility = 'Visible'; $u.TxtNoPick.Visibility = 'Collapsed'; $u.BtnPlay.IsEnabled = $true
    $u.DetPic.Content = $g
    $script:UpdatingDetails = $true
    try {
        $u.TxtName.Text = $g.Name
        $u.CmbType.SelectedItem = $g.Type
        if ($u.CmbType.SelectedItem -ne $g.Type) { $u.CmbType.SelectedIndex = -1 }
    } finally { $script:UpdatingDetails = $false }
    $u.TxtStar.Text = if ($g.Favourite) { [string][char]0xE735 } else { [string][char]0xE734 }
    $u.TxtStar.Foreground = if ($g.Favourite) { Get-Brush 'Star' } else { Get-Brush 'Ink' }
    $u.BtnStar.ToolTip = if ($g.Favourite) { 'Take away the star' } else { 'Favourite: give it a star' }
    $there = [IO.File]::Exists($g.Path)
    $u.TxtFile.Text = if ($there) { "$($g.FileName)  $script:Dot  $(Format-Size $g.Size)" } else { "$($g.FileName)  $script:Dot  missing" }
    $u.TxtFile.ToolTip = $g.Path
    $u.TxtFile.Foreground = if ($there) { Get-Brush 'Ink' } else { Get-Brush 'Bad' }
    $swf = if ($there) { [FlashGames.Swf]::Describe($g.Path) } else { '' }
    $u.TxtSwf.Text = if ($swf) { $swf } else { '-' }
    $u.TxtFolder.Text = Split-Path -Parent $g.Path
    $u.TxtFolder.ToolTip = Split-Path -Parent $g.Path
    $u.BtnNoPicture.IsEnabled = [bool]$g.Picture
    $u.BtnFolder.IsEnabled = [IO.Directory]::Exists((Split-Path -Parent $g.Path))
    $by = @(@($g.Developer, $g.Year) | Where-Object { $_ }) -join "  $script:Dot  "
    $u.TxtMadeBy.Text = if ($by) { $by } else { '-' }
    $u.TxtMadeBy.ToolTip = if ($g.Description) { $g.Description } else { $null }
    $u.DetPic.ToolTip = if ($g.Description) { $g.Description } else { $null }
    $u.RunFrom.Text = if ($g.FlashpointId) { 'Flashpoint Archive' } else { '' }
    $u.TxtFromPlain.Visibility = if ($g.FlashpointId) { 'Collapsed' } else { 'Visible' }
}

function Save-GameName {
    $g = Get-PickedGame
    if (-not $g -or $script:UpdatingDetails) { return }
    $n = $script:UI.TxtName.Text.Trim()
    if (-not $n) { $script:UI.TxtName.Text = $g.Name; return }
    if ($n -ceq $g.Name) { return }
    $g.Name = $n
    Save-Library
    $script:View.Refresh()
    Select-Game $g
    Set-Status "Renamed to $n."
}

function Set-GameType([FlashGames.Game]$Game, [string]$Type) {
    if (-not $Game -or $Game.Type -eq $Type) { return }
    $Game.Type = $Type
    Save-Library
    Update-Types
    $script:View.Refresh()
    Update-Details
    Set-Status "$($Game.Name) is now in $Type."
}

function Switch-Favourite([FlashGames.Game]$Game) {
    if (-not $Game) { return }
    $Game.Favourite = -not $Game.Favourite
    Save-Library
    Update-Details
    if ($script:Settings.Tab -eq 'Fav') { Update-View; Update-Types }
    Set-Status $(if ($Game.Favourite) { "$($Game.Name) is a favourite." } else { "$($Game.Name) isn't a favourite now." })
}

function Open-GameFolder([FlashGames.Game]$Game) {
    if (-not $Game) { return }
    if ([IO.File]::Exists($Game.Path)) { Start-Process explorer.exe -ArgumentList "/select,`"$($Game.Path)`"" }
    elseif ([IO.Directory]::Exists((Split-Path -Parent $Game.Path))) { Start-Process explorer.exe -ArgumentList "`"$(Split-Path -Parent $Game.Path)`"" }
}

function Get-ItemFromSource($Source) {
    $o = $Source
    while ($o -and -not ($o -is [Windows.Controls.ListBoxItem])) {
        if ($o -is [Windows.Media.Visual] -or $o -is [Windows.Media.Media3D.Visual3D]) { $o = [Windows.Media.VisualTreeHelper]::GetParent($o) }
        else { $o = [Windows.LogicalTreeHelper]::GetParent($o) }
    }
    return $o
}

function New-MenuEntry([string]$Header, [scriptblock]$OnClick, [bool]$Enabled = $true) {
    $m = New-Object Windows.Controls.MenuItem
    $m.Header = $Header
    $m.IsEnabled = $Enabled
    if ($OnClick) { $m.Add_Click($OnClick) }
    return $m
}

function Show-TileMenu([FlashGames.Game]$Game) {
    <# Right-click on a game. #>
    $cm = New-Object Windows.Controls.ContextMenu
    [void]$cm.Items.Add((New-MenuEntry 'Play' { Invoke-Safely { Start-Game (Get-PickedGame) } }))
    [void]$cm.Items.Add((New-MenuEntry $(if ($Game.Favourite) { 'Take away the star' } else { 'Favourite (give it a star)' }) { Invoke-Safely { Switch-Favourite (Get-PickedGame) } }))
    $typeMenu = New-Object Windows.Controls.MenuItem
    $typeMenu.Header = 'Type'
    foreach ($t in $script:Types) {
        $label = if ($t -eq $Game.Type) { "$t  $([char]0x2713)" } else { $t }
        $mi = New-MenuEntry $label { Invoke-Safely { Set-GameType (Get-PickedGame) ([string]$this.Tag) } }
        $mi.Tag = $t
        [void]$typeMenu.Items.Add($mi)
    }
    # A sub-menu needs its own look: the same rounded box as the menu.
    $typeMenu.Template = [Windows.Markup.XamlReader]::Parse((Expand-Xaml @'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="MenuItem">
  <Grid>
    <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6">
      <DockPanel><TextBlock Text="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="10" DockPanel.Dock="Right" Margin="16,0,0,0" VerticalAlignment="Center" Foreground="{Soft}"/><ContentPresenter ContentSource="Header"/></DockPanel>
    </Border>
    <Popup IsOpen="{Binding IsSubmenuOpen, RelativeSource={RelativeSource TemplatedParent}}" Placement="Right" AllowsTransparency="True" Focusable="False">
      <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
    </Popup>
  </Grid>
  <ControlTemplate.Triggers><Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
</ControlTemplate>
'@))
    [void]$cm.Items.Add($typeMenu)
    [void]$cm.Items.Add((New-MenuEntry 'Rename (F2)' { $script:UI.TxtName.Focus(); $script:UI.TxtName.SelectAll() }))
    [void]$cm.Items.Add((New-Object Windows.Controls.Separator))
    [void]$cm.Items.Add((New-MenuEntry 'Set picture...' { Invoke-Safely { Set-GamePicture (Get-PickedGame) } }))
    [void]$cm.Items.Add((New-MenuEntry 'Remove picture' { Invoke-Safely { $g = Get-PickedGame; Remove-OwnPicture $g; Update-GameImage $g; Save-Library; Update-Details } } ([bool]$Game.Picture)))
    [void]$cm.Items.Add((New-MenuEntry 'Open folder' { Open-GameFolder (Get-PickedGame) }))
    [void]$cm.Items.Add((New-Object Windows.Controls.Separator))
    [void]$cm.Items.Add((New-MenuEntry 'Remove from library...' { Invoke-Safely { Remove-Game (Get-PickedGame) } }))
    $cm.PlacementTarget = $script:UI.LstGames
    $cm.IsOpen = $true
}

try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    if ($script:AppIcon) { $window.Icon = $script:AppIcon }
    $ui = @{}
    foreach ($n in 'BtnAdd', 'BtnPlay', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'ImgLogo', 'TabAll', 'TabFav', 'TabRecent', 'TxtKeys', 'TxtCount', 'DotRuffle', 'TxtRuffle', 'BtnGetRuffle', 'TxtStatus',
        'Details', 'TxtNoPick', 'DetailsBody', 'DetPic', 'BtnStar', 'TxtStar', 'TxtName', 'CmbType', 'TxtFile', 'TxtSwf', 'TxtFolder', 'BtnPlay2', 'BtnPicture', 'BtnNoPicture', 'BtnFolder', 'BtnRemove',
        'LnkFlashpoint', 'BtnEmptyFp', 'TxtMadeBy', 'TxtFromPlain', 'LnkFrom', 'RunFrom', 'BtnClearSearch', 'TxtSearch', 'TxtSearchHint', 'LstTypes', 'CmbSort', 'TxtShowing', 'LstGames', 'PnlEmpty', 'BtnEmptyFolder', 'BtnEmptyFiles', 'TxtNoMatch') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Flash-Games-Player.png'

    # Size and place: about 1500 x 1000 (smaller on a small screen), or where it was last time.
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, 1500)
    $window.Height = [Math]::Min($area.Height, 1000)
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        try {
            $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
            $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
            $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
            if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vw -and $tp + 100 -le $vt + $vh) {
                $window.WindowStartupLocation = 'Manual'
                $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
                if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
            }
        } catch { Write-Verbose 'bad window place' }
    }

    Import-Library
    foreach ($g in $script:Games) { Update-GameImage $g; $g.Missing = -not [IO.File]::Exists($g.Path) }
    $script:TypeFilter = ''
    $script:SearchText = ''
    $script:View = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Games)
    $script:View.Filter = [Predicate[object]] { param($o) Test-ShowGame $o }
    $ui.LstGames.ItemsSource = $script:View

    foreach ($t in $script:Types) { [void]$ui.CmbType.Items.Add($t) }
    $sorts = [ordered]@{ Name = 'Name'; Plays = 'Most played'; Added = 'Newest added' }
    foreach ($k in $sorts.Keys) { $i = New-Object Windows.Controls.ComboBoxItem; $i.Content = $sorts[$k]; $i.Tag = $k; [void]$ui.CmbSort.Items.Add($i); if ($k -eq $script:Settings.Sort) { $ui.CmbSort.SelectedItem = $i } }
    if ($ui.CmbSort.SelectedIndex -lt 0) { $ui.CmbSort.SelectedIndex = 0; $script:Settings.Sort = 'Name' }
    switch ($script:Settings.Tab) { 'Fav' { $ui.TabFav.IsChecked = $true } 'Recent' { $ui.TabRecent.IsChecked = $true } default { $ui.TabAll.IsChecked = $true; $script:Settings.Tab = 'All' } }

    # Tabs, types, sort and search.
    foreach ($pair in @(@($ui.TabAll, 'All'), @($ui.TabFav, 'Fav'), @($ui.TabRecent, 'Recent'))) {
        $pair[0].Uid = $pair[1]
        $pair[0].Add_Checked({ Invoke-Safely { $script:Settings.Tab = $this.Uid; Update-Types; Update-View } })
    }
    $ui.LstTypes.Add_SelectionChanged({
            if ($script:UpdatingTypes) { return }
            $r = $script:UI.LstTypes.SelectedItem
            $script:TypeFilter = if ($r) { [string]$r.Key } else { '' }
            Invoke-Safely { Update-View }
        })
    $ui.CmbSort.Add_SelectionChanged({ $i = $script:UI.CmbSort.SelectedItem; if ($i) { $script:Settings.Sort = [string]$i.Tag; Invoke-Safely { Update-View } } })
    $searchTimer = New-Object Windows.Threading.DispatcherTimer
    $searchTimer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:SearchTimer = $searchTimer
    $searchTimer.Add_Tick({ $script:SearchTimer.Stop(); $script:SearchText = $script:UI.TxtSearch.Text.Trim(); Invoke-Safely { Update-Types; Update-View } })
    $ui.TxtSearch.Add_TextChanged({
            $has = [bool]$script:UI.TxtSearch.Text
            $script:UI.TxtSearchHint.Visibility = if ($has) { 'Collapsed' } else { 'Visible' }
            $script:UI.BtnClearSearch.IsEnabled = $has
            $script:SearchTimer.Stop(); $script:SearchTimer.Start()
        })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape') { $e.Handled = $true; $script:UI.TxtSearch.Clear() } elseif ($e.Key -eq 'Down') { $e.Handled = $true; if ($script:UI.LstGames.Items.Count) { if ($script:UI.LstGames.SelectedIndex -lt 0) { $script:UI.LstGames.SelectedIndex = 0 }; $c = $script:UI.LstGames.ItemContainerGenerator.ContainerFromIndex($script:UI.LstGames.SelectedIndex); if ($c) { [void]$c.Focus() } } } })
    $ui.BtnClearSearch.Add_Click({ $script:UI.TxtSearch.Clear(); [void]$script:UI.TxtSearch.Focus() })

    # The games.
    $ui.LstGames.Add_SelectionChanged({ Invoke-Safely { Update-Details } })
    $ui.LstGames.Add_MouseDoubleClick({ param($s, $e) $it = Get-ItemFromSource $e.OriginalSource; if ($it) { Invoke-Safely { Start-Game (Get-PickedGame) } } })
    $ui.LstGames.Add_PreviewMouseRightButtonDown({ param($s, $e) $it = Get-ItemFromSource $e.OriginalSource; if ($it) { $it.IsSelected = $true; [void]$it.Focus() } })
    $ui.LstGames.Add_PreviewMouseRightButtonUp({ param($s, $e) $it = Get-ItemFromSource $e.OriginalSource; if ($it) { $e.Handled = $true; Invoke-Safely { Show-TileMenu (Get-PickedGame) } } })
    $ui.LstGames.Add_PreviewKeyDown({
            param($s, $e)
            switch ($e.Key) {
                'Enter' { $e.Handled = $true; Invoke-Safely { Start-Game (Get-PickedGame) } }
                'Delete' { $e.Handled = $true; Invoke-Safely { Remove-Game (Get-PickedGame) } }
                'Apps' { $g = Get-PickedGame; if ($g) { $e.Handled = $true; Invoke-Safely { Show-TileMenu $g } } }
            }
        })

    # The game picked.
    $ui.TxtName.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Enter') { $e.Handled = $true; Invoke-Safely { Save-GameName } } elseif ($e.Key -eq 'Escape') { $e.Handled = $true; $g = Get-PickedGame; if ($g) { $script:UI.TxtName.Text = $g.Name } } })
    $ui.TxtName.Add_LostKeyboardFocus({ Invoke-Safely { Save-GameName } })
    $ui.CmbType.Add_SelectionChanged({ if ($script:UpdatingDetails) { return }; $t = [string]$script:UI.CmbType.SelectedItem; if ($t) { Invoke-Safely { Set-GameType (Get-PickedGame) $t } } })
    $ui.BtnStar.Add_Click({ Invoke-Safely { Switch-Favourite (Get-PickedGame) } })
    $ui.BtnPlay2.Add_Click({ Invoke-Safely { Start-Game (Get-PickedGame) } })
    $ui.BtnPicture.Add_Click({ Invoke-Safely { Set-GamePicture (Get-PickedGame) } })
    $ui.BtnNoPicture.Add_Click({ Invoke-Safely { $g = Get-PickedGame; Remove-OwnPicture $g; Update-GameImage $g; Save-Library; Update-Details; Set-Status "Took away the picture you set for $($g.Name)." } })
    $ui.BtnFolder.Add_Click({ Open-GameFolder (Get-PickedGame) })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-Game (Get-PickedGame) } })

    # Top bar.
    $ui.BtnPlay.Add_Click({ Invoke-Safely { Start-Game (Get-PickedGame) } })
    $ui.BtnAdd.Add_Click({
            $cm = New-Object Windows.Controls.ContextMenu
            [void]$cm.Items.Add((New-MenuEntry 'Add a folder of games...' { Invoke-Safely { Add-GamesFolder } }))
            [void]$cm.Items.Add((New-MenuEntry 'Add game files (.swf)...' { Invoke-Safely { Add-GameFiles } }))
            [void]$cm.Items.Add((New-Object Windows.Controls.Separator))
            [void]$cm.Items.Add((New-MenuEntry 'Import from the Flashpoint Archive...' { Invoke-Safely { Show-FlashpointImport } }))
            [void]$cm.Items.Add((New-MenuEntry 'Find games... (Flashpoint Archive website)' { Open-Flashpoint }))
            [void]$cm.Items.Add((New-MenuEntry 'Look for new games in my folders' { Invoke-Safely { $n = Invoke-Scan; Update-Types; Update-View; Set-Status $(if ($n) { "Found $(Format-Count $n 'new game')." } else { 'No new games found.' }) } } (@($script:Settings.Folders).Count -gt 0)))
            $cm.PlacementTarget = $script:UI.BtnAdd
            $cm.Placement = 'Bottom'
            $cm.IsOpen = $true
        })
    $ui.LnkFlashpoint.Add_Click({ Open-Flashpoint })
    $ui.BtnEmptyFp.Add_Click({ Invoke-Safely { Show-FlashpointImport } })
    $ui.LnkFrom.Add_Click({ $g = Get-PickedGame; if ($g -and $g.FlashpointId) { try { Start-Process ($script:FpViewUrl + $g.FlashpointId) } catch { Set-Status "Couldn't open the web page: $($_.Exception.Message)" 'Bad' } } })
    $ui.BtnEmptyFolder.Add_Click({ Invoke-Safely { Add-GamesFolder } })
    $ui.BtnEmptyFiles.Add_Click({ Invoke-Safely { Add-GameFiles } })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $script:Window })
    $ui.BtnGetRuffle.Add_Click({ Invoke-Safely { [void](Show-GetRuffle) } })

    $window.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) -ne 0
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
            elseif ($ctrl -and $e.Key -eq 'F') { $e.Handled = $true; [void]$script:UI.TxtSearch.Focus(); $script:UI.TxtSearch.SelectAll() }
            elseif ($e.Key -eq 'F2' -and (Get-PickedGame)) { $e.Handled = $true; [void]$script:UI.TxtName.Focus(); $script:UI.TxtName.SelectAll() }
        })

    $window.Add_ContentRendered({
            Invoke-Safely {
                Update-Types
                Update-View
                if (@($script:Settings.Folders).Count) {
                    $n = Invoke-Scan
                    if ($n) { Update-Types; Update-View; Set-Status "Found $(Format-Count $n 'new game') in your games folders." }
                }
                Update-RuffleStatus
                if ($script:StartWarning) { Set-Status $script:StartWarning 'Bad' }
                elseif (-not $script:Games.Count) { Set-Status 'Welcome. Add a folder of games, or game files, to start your library.' }
                elseif (-not $script:UI.TxtStatus.Text) { Set-Status 'Pick a game and press Play, or double-click it.' }
                if ($env:FGP_TEST_HOOK) { . $env:FGP_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            param($win, $e)
            Stop-GameServer
            if ($script:Servers.Count) {
                $names = (@($script:Servers | ForEach-Object Name | Select-Object -Unique) -join ', ')
                if (-not (Show-AppMessage -Text "$names is still being played. Games from the Flashpoint Archive get their files through this app, so they may stop working if it closes.`n`nClose anyway?" -YesText 'Close' -NoText 'Keep it open')) { $e.Cancel = $true; return }
            }
            Stop-GameServer -All
            try { Save-GameName } catch { Write-Verbose 'name' }
            $b = $script:Window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($script:Window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
    Write-AppLog 'Closed.'
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($where) $($_.Exception.Message)"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}
