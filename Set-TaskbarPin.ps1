function Set-TaskbarPin {
    # Version 1.9.0
    <#
        .EXAMPLE
        Set-TaskbarPin firefox
        Set-TaskbarPin "C:\App1.lnk;C:\Windows\regedit.exe;C:\MyFolder;C:\Tools\*.exe" -AllUsers
        Set-TaskbarPin "shell:AppsFolder\Microsoft.WindowsCalculator_8wekyb3d8bbwe!App"
        Set-TaskbarPin "uwp:Microsoft.WindowsCalculator_8wekyb3d8bbwe!App"
        Set-TaskbarPin -Unpin * -AllUsers
        Set-TaskbarPin "C:\MyApp.lnk;C:\Windows\System32\services.msc;C:\Windows\System32\main.cpl" -Silent
    #>
    param(
        [Parameter(Position = 0)]
        [Alias('Path', 'File', 'Files')][string[]]$Pin,
        [Alias('Remove')]               [switch]$Unpin,
        [Alias('S')]                    [switch]$Silent,
        [Alias('Everyone', 'All')]      [switch]$AllUsers
    )
    $ErrorActionPreference = 'Stop'
    Set-StrictMode -Off
    #region 64-BIT HOST
    $NativePowerShellPath = [IO.Path]::Combine($env:SystemRoot, 'Sysnative\WindowsPowerShell\v1.0\powershell.exe')
    if ($env:PROCESSOR_ARCHITEW6432 -and [IO.File]::Exists($NativePowerShellPath)) {
        $NativeRunFilePath  = [IO.Path]::Combine([IO.Path]::GetTempPath(), "Set-TaskbarPin-$([Guid]::NewGuid().ToString('N')).ps1")
        $NativeRunPolicy    = [string](Get-ExecutionPolicy)
        if ('Bypass', 'Unrestricted' -notcontains $NativeRunPolicy) { $NativeRunPolicy = 'RemoteSigned' }
        $NativeRunArguments = "-NoProfile -ExecutionPolicy $NativeRunPolicy -File `"$NativeRunFilePath`""
        foreach ($BoundParameterName in $PSBoundParameters.Keys) {
            $BoundParameterValue = $PSBoundParameters[$BoundParameterName]
            if ($BoundParameterValue -isnot [switch]) { $NativeRunArguments += " -$BoundParameterName `"$(($BoundParameterValue -join ';').Replace('"', '') -replace '(\\+)$', '$1$1')`"" }
            elseif ($BoundParameterValue)             { $NativeRunArguments += " -$BoundParameterName" }
        }
        $NativeRunStartInfo = New-Object System.Diagnostics.ProcessStartInfo($NativePowerShellPath, $NativeRunArguments)
        $NativeRunStartInfo.UseShellExecute = $false
        if ([IO.Directory]::Exists($PWD.ProviderPath)) { $NativeRunStartInfo.WorkingDirectory = $PWD.ProviderPath }
        try {
            [IO.File]::WriteAllText($NativeRunFilePath, $MyInvocation.MyCommand.Definition, [System.Text.Encoding]::UTF8)
            [System.Diagnostics.Process]::Start($NativeRunStartInfo).WaitForExit()
        } finally { [IO.File]::Delete($NativeRunFilePath) }
        return
    }
    #region CONSOLE
    function Write-Console {
        param([string]$Message, [string]$Color = 'White', [switch]$NoNewline)
        if ($Silent) { return }
        $WriteHostParams = @{ Object = $Message; ForegroundColor = $Color }
        if ($NoNewline) { $WriteHostParams['NoNewline'] = $true }
        Write-Host @WriteHostParams
    }
    function Write-Banner {
        param([string]$Label, [string]$LabelBackground, [string]$Detail)
        if ($Silent) { return }
        Write-Host ''; Write-Host "  $Label  " -ForegroundColor White -BackgroundColor $LabelBackground -NoNewline; Write-Host "  $Detail"; Write-Host ''
    }
    #region TEMPORARY SHORTCUTS
    $script:TemporaryShortcutRoot  = [IO.Path]::Combine([IO.Path]::GetTempPath(), "Set-TaskbarPin-$([Guid]::NewGuid().ToString('N'))")
    $script:TemporaryShortcutCount = 0
    function Get-TemporaryShortcutPath {
        param([string]$ShortcutFileName)
        $script:TemporaryShortcutCount++
        $TemporaryShortcutDirectory = [IO.Path]::Combine($script:TemporaryShortcutRoot, [string]$script:TemporaryShortcutCount)
        $null = [IO.Directory]::CreateDirectory($TemporaryShortcutDirectory)
        return [IO.Path]::Combine($TemporaryShortcutDirectory, $ShortcutFileName)
    }
    #region ENVIRONMENT
    function Test-RegistrySubKeyExists {
        param($RegistryRootKey, [string]$RegistrySubKeyPath)
        $ProbeHandle = $null
        try { $ProbeHandle = $RegistryRootKey.OpenSubKey($RegistrySubKeyPath, $false) } catch { }
        if ($ProbeHandle) { $ProbeHandle.Close(); return $true }
        return $false
    }
    function Get-RegistryText {
        param($RegistryRootKey, [string]$RegistrySubKeyPath, [string]$ValueName)
        $ValueKey = $null
        try { $ValueKey = $RegistryRootKey.OpenSubKey($RegistrySubKeyPath, $false) } catch { }
        if (-not $ValueKey) { return '' }
        try { return [string]$ValueKey.GetValue($ValueName, '') } finally { $ValueKey.Close() }
    }
    $UserAccountSidPattern = '^S-1-(5-21|12-1)(-\d+)+$'
    $SystemAccountSID      = 'S-1-5-18'
    $TaskBarRelativeAppDataPath     = 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
    $QuickLaunchRelativeAppDataPath = 'Microsoft\Internet Explorer\Quick Launch'
    $StartMenuRelativeAppDataPath   = 'Microsoft\Windows\Start Menu'
    $ExecutionAliasRelativePath     = 'Microsoft\WindowsApps'
    $TaskBandRegistrySubKey         = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband'
    $ProfileListRegistrySubKey      = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $DoNotExpandRegistryOption  = [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
    $BinaryRegistryValueKind    = [Microsoft.Win32.RegistryValueKind]::Binary
    $DwordRegistryValueKind     = [Microsoft.Win32.RegistryValueKind]::DWord
    $WindowsBuildNumber  = [Environment]::OSVersion.Version.Build
    $RegistryBuildNumber = 0
    if ([int]::TryParse((Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber'), [ref]$RegistryBuildNumber)) { $WindowsBuildNumber = $RegistryBuildNumber }
    $TaskbarUsesQuickLaunch        = $WindowsBuildNumber -lt 7600
    $CurrentWindowsIdentity        = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $CurrentUserSecurityIdentifier = $CurrentWindowsIdentity.User.Value
    $IsRunningCrossUser             = $false
    $InteractiveSessionUserSID      = $null
    $EffectivePrimaryUserSID        = $CurrentUserSecurityIdentifier
    $PrimaryRoamingAppDataDirectory = [Environment]::GetFolderPath('ApplicationData')
    $PrimaryLocalAppDataDirectory   = [Environment]::GetFolderPath('LocalApplicationData')
    $PrimaryStartMenuDirectory      = [Environment]::GetFolderPath('StartMenu')
    $CurrentProcessSessionId        = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    foreach ($CandidateSidKeyName in [Microsoft.Win32.Registry]::Users.GetSubKeyNames()) {
        if ($CandidateSidKeyName -notmatch $UserAccountSidPattern) { continue }
        if (Test-RegistrySubKeyExists ([Microsoft.Win32.Registry]::Users) "$CandidateSidKeyName\Volatile Environment\$CurrentProcessSessionId") { $InteractiveSessionUserSID = $CandidateSidKeyName; break }
    }
    if ($InteractiveSessionUserSID -and $InteractiveSessionUserSID -ne $CurrentUserSecurityIdentifier) {
        $IsRunningCrossUser             = $true
        $EffectivePrimaryUserSID        = $InteractiveSessionUserSID
        $PrimaryRoamingAppDataDirectory = Get-RegistryText ([Microsoft.Win32.Registry]::Users) "$InteractiveSessionUserSID\Volatile Environment" 'APPDATA'
        $PrimaryLocalAppDataDirectory   = Get-RegistryText ([Microsoft.Win32.Registry]::Users) "$InteractiveSessionUserSID\Volatile Environment" 'LOCALAPPDATA'
        $PrimaryStartMenuDirectory      = ''
        $InteractiveUserProfilePath     = Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) "$ProfileListRegistrySubKey\$InteractiveSessionUserSID" 'ProfileImagePath'
        if (-not $PrimaryRoamingAppDataDirectory -and $InteractiveUserProfilePath) { $PrimaryRoamingAppDataDirectory = [IO.Path]::Combine($InteractiveUserProfilePath, 'AppData\Roaming') }
        if (-not $PrimaryLocalAppDataDirectory -and $InteractiveUserProfilePath)   { $PrimaryLocalAppDataDirectory   = [IO.Path]::Combine($InteractiveUserProfilePath, 'AppData\Local') }
        if ($PrimaryRoamingAppDataDirectory) { $PrimaryStartMenuDirectory = [IO.Path]::Combine($PrimaryRoamingAppDataDirectory, $StartMenuRelativeAppDataPath) }
    }
    $TaskBarPinnedDirectory = ''
    $QuickLaunchDirectory   = ''
    if ($PrimaryRoamingAppDataDirectory) {
        $TaskBarPinnedDirectory = [IO.Path]::Combine($PrimaryRoamingAppDataDirectory, $TaskBarRelativeAppDataPath)
        $QuickLaunchDirectory   = [IO.Path]::Combine($PrimaryRoamingAppDataDirectory, $QuickLaunchRelativeAppDataPath)
    }
    $StartMenuDirectories = @(@([IO.Path]::Combine($env:ProgramData, $StartMenuRelativeAppDataPath), $PrimaryStartMenuDirectory) | Where-Object { $_ })
    $TaskBarDirectoryExists     = [IO.Directory]::Exists($TaskBarPinnedDirectory)
    $QuickLaunchDirectoryExists = [IO.Directory]::Exists($QuickLaunchDirectory)
    $TaskBandRegistryKeyExists  = if ($IsRunningCrossUser) { Test-RegistrySubKeyExists ([Microsoft.Win32.Registry]::Users) "$EffectivePrimaryUserSID\$TaskBandRegistrySubKey" } else { Test-RegistrySubKeyExists ([Microsoft.Win32.Registry]::CurrentUser) $TaskBandRegistrySubKey }
    $PrimaryUserHasPinList      = -not $TaskbarUsesQuickLaunch -and $TaskBandRegistryKeyExists -and ($TaskBarDirectoryExists -or ($TaskBarPinnedDirectory -and $EffectivePrimaryUserSID -match $UserAccountSidPattern))
    #region INPUT VALIDATION
    $RelativeInputDirectories = @($PWD.ProviderPath)
    $LiteralSemicolonSentinel = [string][char]1
    $Pin = $Pin -join ';'
    $ParsedInputItems = @("$Pin".Replace(';;', $LiteralSemicolonSentinel) -split ';' | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.Replace($LiteralSemicolonSentinel, ';').Trim([char[]]' "')) } | Where-Object { $_ })
    if ($ParsedInputItems.Count -eq 0) { Write-Console 'ERROR : Specify -Pin' -Color Red; return }
    $ParsedInputItems = @($ParsedInputItems | ForEach-Object {
        if     ($_.StartsWith('uwp:', [StringComparison]::OrdinalIgnoreCase))                                            { 'shell:AppsFolder\' + $_.Substring(4) }
        elseif ($_.StartsWith('shell:AppsFolder\', [StringComparison]::OrdinalIgnoreCase))                               { 'shell:AppsFolder\' + $_.Substring(17) }
        elseif ($_ -match '!' -and $_ -notmatch '[/\\]' -and -not (Test-Path -LiteralPath $_ -PathType Leaf -ErrorAction SilentlyContinue)) { 'shell:AppsFolder\' + $_ }
        else                                                                                                             { $_ }
    })
    #region ELEVATION CHECK
    function Test-IsAdmin {
        $CurrentPrincipal = New-Object Security.Principal.WindowsPrincipal($CurrentWindowsIdentity)
        return $CurrentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    if ($AllUsers -and -not (Test-IsAdmin)) { Write-Console 'ERROR : -AllUsers requires elevation' -Color Red; return }
    #region NATIVE HELPER
    $TaskbarNotifierSource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
public class TaskbarNotifier {
    [DllImport("shell32.dll")] protected static extern void ILFree(IntPtr pidl);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHParseDisplayName(string pszName, IntPtr pbc, out IntPtr ppidl, uint sfgaoIn, out uint psfgaoOut);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SHSimpleIDListFromPath(string pszPath);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IntPtr ppv);
    [DllImport("shell32.dll")] static extern int SHGetKnownFolderPath(ref Guid rfid, uint dwFlags, IntPtr hToken, out IntPtr ppszPath);
    [DllImport("shell32.dll")] static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] protected static extern IntPtr FindWindowEx(IntPtr hWndParent, IntPtr hWndChildAfter, string lpszClass, string lpszWindow);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("ole32.dll")] protected static extern int CoCreateInstance(ref Guid rclsid, IntPtr pUnk, uint ctx, ref Guid riid, out IntPtr ppv);
    [DllImport("ntdll.dll")] static extern int NtQueryWnfStateData(ref ulong StateName, IntPtr TypeId, IntPtr ExplicitScope, out uint ChangeStamp, IntPtr Buffer, ref uint BufferSize);
    [DllImport("ntdll.dll")] static extern int RtlSubscribeWnfStateChangeNotification(out IntPtr Subscription, ulong StateName, uint ChangeStamp, WnfCallback Callback, IntPtr CallbackContext, IntPtr TypeId, uint SerializationGroup, uint Flags);
    [DllImport("ntdll.dll")] static extern int RtlUnsubscribeWnfNotificationWaitForCompletion(IntPtr Subscription);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int WnfCallback(ulong StateName, uint ChangeStamp, IntPtr TypeId, IntPtr CallbackContext, IntPtr Buffer, uint BufferSize);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate uint FnRelease(IntPtr p);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetAppIDForShortcut(IntPtr p, IntPtr psi, out IntPtr appId);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetAppIDForWindow(IntPtr p, IntPtr window, out IntPtr appId, IntPtr pinningPrevented, out int isExplicit, IntPtr shortcutIsValid);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetShortcutForPath(IntPtr p, [MarshalAs(UnmanagedType.LPWStr)] string path, out IntPtr psi, out IntPtr appId);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetShortcutForAppId(IntPtr p, [MarshalAs(UnmanagedType.LPWStr)] string appId, out IntPtr psi);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetDisplayName(IntPtr p, uint form, out IntPtr name);
    static readonly Guid CLSID_AppResolver = new Guid("660B90C8-73A9-4B58-8CAE-355B7F55341B");
    static readonly Guid[] IID_AppResolvers = { new Guid("DE25675A-72DE-44B4-9373-05170450C140"), new Guid("46A6EEFF-908E-4DC6-92A6-64BE9177B41C") };
    protected static readonly Guid IID_IShellItem = new Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE");
    protected delegate T StaFunc<T>();
    protected static T RunOnSTA<T>(StaFunc<T> fn) {
        if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA) return fn();
        T result = default(T);
        Exception error = null;
        Thread staThread = new Thread(delegate() {
            try { result = fn(); }
            catch (Exception ex) { error = ex; }
        });
        staThread.SetApartmentState(ApartmentState.STA);
        staThread.Start();
        staThread.Join();
        if (error != null) throw new InvalidOperationException(error.Message, error);
        return result;
    }
    protected static T Vtbl<T>(IntPtr vtbl, int slot) where T : class {
        return (T)(object)Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(vtbl, slot * IntPtr.Size), typeof(T));
    }
    protected static T Slot<T>(IntPtr comObject, int slot) where T : class { return Vtbl<T>(Marshal.ReadIntPtr(comObject), slot); }
    protected static void Release(IntPtr ppv) { Vtbl<FnRelease>(Marshal.ReadIntPtr(ppv), 2)(ppv); }
    protected static void Release(IntPtr ppv, IntPtr vtbl) { Vtbl<FnRelease>(vtbl, 2)(ppv); }
    protected static string TakeString(IntPtr text) {
        try { return Marshal.PtrToStringUni(text) ?? ""; } finally { Marshal.FreeCoTaskMem(text); }
    }
    protected static IntPtr CreateItem(string parsingName) {
        Guid iid = IID_IShellItem; IntPtr item;
        return SHCreateItemFromParsingName(parsingName, IntPtr.Zero, ref iid, out item) == 0 ? item : IntPtr.Zero;
    }
    protected static string ItemDisplayName(IntPtr item, uint form) {
        IntPtr name;
        return Slot<FnGetDisplayName>(item, 5)(item, form, out name) != 0 || name == IntPtr.Zero ? "" : TakeString(name);
    }
    protected static IntPtr ParseDisplayName(string name) {
        IntPtr pidl; uint sfgao;
        if (SHParseDisplayName(name, IntPtr.Zero, out pidl, 0, out sfgao) == 0) return pidl;
        return IntPtr.Zero;
    }
    static IntPtr CreateResolver(bool currentOnly) {
        foreach (Guid candidate in IID_AppResolvers) {
            Guid cls = CLSID_AppResolver, iid = candidate; IntPtr resolver;
            if (CoCreateInstance(ref cls, IntPtr.Zero, 0x17, ref iid, out resolver) == 0) return resolver;
            if (currentOnly) break;
        }
        return IntPtr.Zero;
    }
    public static string GetShortcutAppId(string lnkPath) {
        return RunOnSTA<string>(delegate() {
            IntPtr item = CreateItem(lnkPath), resolver = IntPtr.Zero, appId;
            if (item == IntPtr.Zero) return "";
            try {
                resolver = CreateResolver(false);
                if (resolver == IntPtr.Zero || Slot<FnGetAppIDForShortcut>(resolver, 3)(resolver, item, out appId) != 0 || appId == IntPtr.Zero) return "";
                return TakeString(appId);
            } finally {
                if (resolver != IntPtr.Zero) Release(resolver);
                Release(item);
            }
        });
    }
    public static string GetProgramShortcut(string programPath) { return FindKnownShortcut(programPath, true); }
    public static string GetApplicationShortcut(string appId) { return FindKnownShortcut(appId, false); }
    static string FindKnownShortcut(string name, bool isProgramPath) {
        return RunOnSTA<string>(delegate() {
            IntPtr resolver = CreateResolver(true), item = IntPtr.Zero, appId = IntPtr.Zero;
            if (resolver == IntPtr.Zero) return "";
            try {
                int hr = isProgramPath ? Slot<FnGetShortcutForPath>(resolver, 9)(resolver, name, out item, out appId) : Slot<FnGetShortcutForAppId>(resolver, 8)(resolver, name, out item);
                return hr == 0 && item != IntPtr.Zero ? ItemDisplayName(item, 0x80058000) : "";
            } finally {
                if (appId != IntPtr.Zero) Marshal.FreeCoTaskMem(appId);
                if (item != IntPtr.Zero) Release(item);
                Release(resolver);
            }
        });
    }
    public static string GetAppIdFile(string appId) {
        if (appId.Length > 3 && appId[1] == ':' && appId[2] == '\\') return appId;
        if (appId.Length < 40 || appId[0] != '{' || appId[37] != '}' || appId[38] != '\\') return "";
        Guid folder; IntPtr folderPath;
        try { folder = new Guid(appId.Substring(0, 38)); } catch (FormatException) { return ""; }
        if (SHGetKnownFolderPath(ref folder, 0, IntPtr.Zero, out folderPath) != 0) return "";
        return System.IO.Path.Combine(TakeString(folderPath), appId.Substring(39));
    }
    public static void NotifyShortcutChanged(string lnkPath) {
        IntPtr pathPtr = Marshal.StringToHGlobalUni(lnkPath);
        try {
            SHChangeNotify(0x00000001, 0x1005, pathPtr, pathPtr);
            SHChangeNotify(0x00002000, 0x1005, pathPtr, IntPtr.Zero);
        } finally { Marshal.FreeHGlobal(pathPtr); }
    }
    public static List<string> GetWindowAppIds() {
        IntPtr resolver = CreateResolver(true), window = IntPtr.Zero, appId; int isExplicit;
        if (resolver == IntPtr.Zero) return null;
        List<string> appIds = new List<string>();
        try {
            FnGetAppIDForWindow getAppId = Slot<FnGetAppIDForWindow>(resolver, 5);
            while ((window = FindWindowEx(IntPtr.Zero, window, null, null)) != IntPtr.Zero) {
                if (IsWindowVisible(window) && getAppId(resolver, window, out appId, IntPtr.Zero, out isExplicit, IntPtr.Zero) == 0 && appId != IntPtr.Zero) appIds.Add(TakeString(appId).ToUpperInvariant());
            }
        } finally { Release(resolver); }
        return appIds;
    }
    protected static readonly Dictionary<string, byte[]> ApplicationItems = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
    public static void NotifyShortcutsRemoved(string[] lnkPaths, string[] appIds, string[] otherShortcuts) {
        RunOnSTA<bool>(delegate() {
            List<string> openAppIds = GetWindowAppIds(); bool isOneOpen = false; byte[] applicationItem;
            for (int i = 0; i < lnkPaths.Length; i++) {
                IntPtr shortcut = SHSimpleIDListFromPath(lnkPaths[i]), item = IntPtr.Zero;
                if (openAppIds == null || openAppIds.Contains(appIds[i].ToUpperInvariant())) {
                    isOneOpen = true;
                    bool isPackaged = appIds[i].IndexOf('!') > 0;
                    string itemName = isPackaged ? "shell:AppsFolder\\" + appIds[i] : otherShortcuts != null ? otherShortcuts[i] : GetApplicationShortcut(appIds[i]);
                    if (!isPackaged && !string.Equals(GetShortcutAppId(itemName), appIds[i], StringComparison.OrdinalIgnoreCase)) itemName = GetAppIdFile(appIds[i]);
                    if (itemName.Length > 0) item = ParseDisplayName(itemName);
                    if (item == IntPtr.Zero && ApplicationItems.TryGetValue(appIds[i], out applicationItem)) { item = Marshal.AllocCoTaskMem(applicationItem.Length); Marshal.Copy(applicationItem, 0, item, applicationItem.Length); }
                    if (item == IntPtr.Zero) SHChangeNotify(0x00002000, 0x1000, shortcut, IntPtr.Zero);
                    else {
                        SHChangeNotify(0x00000001, 0x1000, shortcut, item);
                        SHChangeNotify(0x00002000, 0x1000, item, shortcut);
                        ILFree(item);
                    }
                }
                if (shortcut != IntPtr.Zero) ILFree(shortcut);
            }
            IntPtr folder = SHSimpleIDListFromPath(System.IO.Path.GetDirectoryName(lnkPaths[0]));
            SHChangeNotify(0x00001000, 0x1000, folder, IntPtr.Zero);
            if (folder != IntPtr.Zero) ILFree(folder);
            RefreshShortcutList(lnkPaths, appIds, otherShortcuts != null, isOneOpen && openAppIds != null);
            return true;
        });
    }
    const ulong WNF_SHEL_APPRESOLVER_SCAN = 0x0D83063EA3BC5075;
    static void RefreshShortcutList(string[] lnkPaths, string[] appIds, bool isOtherAccount, bool isOneOpen) {
        ulong state = WNF_SHEL_APPRESOLVER_SCAN; uint lastList = 0, size = 0; bool isNextInUse = !isOneOpen;
        int session = System.Diagnostics.Process.GetCurrentProcess().SessionId;
        IntPtr window = IntPtr.Zero, subscription = IntPtr.Zero;
        using (AutoResetEvent isPublished = new AutoResetEvent(false)) {
            WnfCallback onPublished = delegate(ulong name, uint list, IntPtr type, IntPtr context, IntPtr data, uint length) {
                if (list != lastList && (length < 4 || Marshal.ReadInt32(data) == session)) isPublished.Set();
                return 0;
            };
            try {
                if (isOtherAccount && isOneOpen) NtQueryWnfStateData(ref state, IntPtr.Zero, IntPtr.Zero, out lastList, IntPtr.Zero, ref size);
                while ((window = FindWindowEx(new IntPtr(-3), window, null, "AppResolver_NotifyWnd")) != IntPtr.Zero) PostMessage(window, 0x113, new IntPtr(2), IntPtr.Zero);
                System.Diagnostics.Stopwatch elapsed = System.Diagnostics.Stopwatch.StartNew();
                for (int i = 0; i < lnkPaths.Length; i++) {
                    while (isOtherAccount ? !isNextInUse : string.Equals(GetApplicationShortcut(appIds[i]), lnkPaths[i], StringComparison.OrdinalIgnoreCase)) {
                        if (subscription == IntPtr.Zero && RtlSubscribeWnfStateChangeNotification(out subscription, state, lastList, onPublished, IntPtr.Zero, IntPtr.Zero, 0, 0) != 0) return;
                        isNextInUse = isPublished.WaitOne((int)Math.Max(0, 3000 - elapsed.ElapsedMilliseconds), false);
                        if (!isNextInUse) return;
                    }
                }
            } finally {
                if (subscription != IntPtr.Zero) RtlUnsubscribeWnfNotificationWaitForCompletion(subscription);
                GC.KeepAlive(onPublished);
            }
        }
    }
    protected static IntPtr FindPinnedItemsBand() {
        IntPtr taskbar = IntPtr.Zero, pinnedItemsBand = IntPtr.Zero;
        while (pinnedItemsBand == IntPtr.Zero && (taskbar = FindWindowEx(IntPtr.Zero, taskbar, "Shell_TrayWnd", null)) != IntPtr.Zero) {
            IntPtr reBarWindow = FindWindowEx(taskbar, IntPtr.Zero, "ReBarWindow32", null);
            if (reBarWindow != IntPtr.Zero) pinnedItemsBand = FindWindowEx(reBarWindow, IntPtr.Zero, "MSTaskSwWClass", null);
        }
        return pinnedItemsBand;
    }
    public static void SendPinNotify() {
        IntPtr pinnedItemsBand = FindPinnedItemsBand();
        if (pinnedItemsBand != IntPtr.Zero) PostMessage(pinnedItemsBand, 0x446, IntPtr.Zero, IntPtr.Zero);
    }
}
'@
    function Initialize-NativeHelper {
        $NativeHelperType = 'TaskbarPin' -as [Type]
        if ($NativeHelperType) {
            $HelperVersionField = $NativeHelperType.GetField('HelperVersion')
            if (-not $HelperVersionField -or $HelperVersionField.GetValue($null) -ne '1.9.0') { throw 'This PowerShell session holds the helper of another Pin-Taskbar version : run the script in a new PowerShell session.' }
            return
        }
Add-Type -TypeDefinition ($TaskbarNotifierSource + @'

public class TaskbarPin : TaskbarNotifier {
    public const string HelperVersion = "1.9.0";
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr ILCreateFromPathW(string pszPath);
    [DllImport("shell32.dll")] static extern IntPtr ILFindLastID(IntPtr pidl);
    [DllImport("shell32.dll")] static extern IntPtr ILFindChild(IntPtr pidlParent, IntPtr pidlChild);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern uint ExtractIconExW(string lpszFile, int nIconIndex, IntPtr phiconLarge, IntPtr phiconSmall, uint nIcons);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out IntPtr lpdwResult);
    [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr hwnd, uint dwId, ref Guid riid, out IntPtr ppvObject);
    [DllImport("dwmapi.dll")] static extern int DwmFlush();
    [DllImport("ole32.dll")] static extern int PropVariantClear(IntPtr pvar);
    [DllImport("ole32.dll")] static extern int CreateStreamOnHGlobal(IntPtr hGlobal, bool fDeleteOnRelease, out IntPtr ppstm);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateMutexExW(IntPtr lpMutexAttributes, string lpName, uint dwFlags, uint dwDesiredAccess);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReleaseMutex(IntPtr hMutex);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr hObject);
    [DllImport("shell32.dll")] static extern int SHCreateItemFromIDList(IntPtr pidl, ref Guid riid, out IntPtr ppv);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern bool SHGetPathFromIDListW(IntPtr pidl, System.Text.StringBuilder pszPath);
    [DllImport("shell32.dll")] static extern int SHGetSpecialFolderLocation(IntPtr hwnd, int csidl, out IntPtr ppidl);
    [DllImport("shell32.dll")] static extern IntPtr ILCombine(IntPtr pidl1, IntPtr pidl2);
    [DllImport("shell32.dll")] static extern int SHBindToObject(IntPtr psf, IntPtr pidl, IntPtr pbc, ref Guid riid, out IntPtr ppv);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SHGetFileInfoW(string pszPath, uint dwFileAttributes, ref ShellFileInfo psfi, uint cbFileInfo, uint uFlags);
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)] static extern int SHLoadIndirectString(string pszSource, System.Text.StringBuilder pszOutBuf, uint cchOutBuf, IntPtr ppvReserved);
    [DllImport("shlwapi.dll")] static extern int StrRetToStrW(IntPtr pstr, IntPtr pidl, out IntPtr ppsz);
    [DllImport("oleaut32.dll")] static extern int VariantClear(IntPtr pvarg);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern uint GetPrivateProfileStringW(string lpAppName, string lpKeyName, string lpDefault, System.Text.StringBuilder lpReturnedString, uint nSize, string lpFileName);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool DeviceIoControl(Microsoft.Win32.SafeHandles.SafeFileHandle hDevice, uint dwIoControlCode, IntPtr lpInBuffer, uint nInBufferSize, byte[] lpOutBuffer, uint nOutBufferSize, out uint lpBytesReturned, IntPtr lpOverlapped);
    [DllImport("wtsapi32.dll", SetLastError = true)] static extern bool WTSQueryUserToken(int sessionId, out IntPtr phToken);
    [DllImport("userenv.dll", SetLastError = true)] static extern bool CreateEnvironmentBlock(out IntPtr lpEnvironment, IntPtr hToken, bool bInherit);
    [DllImport("userenv.dll")] static extern bool DestroyEnvironmentBlock(IntPtr lpEnvironment);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CreateProcessAsUserW(IntPtr hToken, string lpApplicationName, System.Text.StringBuilder lpCommandLine, IntPtr lpProcessAttributes, IntPtr lpThreadAttributes, bool bInheritHandles, uint dwCreationFlags, IntPtr lpEnvironment, string lpCurrentDirectory, ref StartupInfo lpStartupInfo, out ProcessInformation lpProcessInformation);
    [DllImport("advapi32.dll")] static extern int RegNotifyChangeKeyValue(IntPtr hKey, bool bWatchSubtree, uint dwNotifyFilter, Microsoft.Win32.SafeHandles.SafeWaitHandle hEvent, bool fAsynchronous);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern int RegLoadKeyW(IntPtr hKey, string lpSubKey, string lpFile);
    [DllImport("ntdll.dll")] static extern int NtUnloadKeyEx(ref ObjectAttributes TargetKey, Microsoft.Win32.SafeHandles.SafeWaitHandle Event);
    [DllImport("ntdll.dll")] static extern int RtlNtStatusToDosError(int Status);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr processHandle, uint desiredAccess, out IntPtr tokenHandle);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool LookupPrivilegeValueW(string lpSystemName, string lpName, out long lpLuid);
    [DllImport("advapi32.dll", EntryPoint = "AdjustTokenPrivileges", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr tokenHandle, bool disableAll, ref TokenPrivilegePair newState, int bufferLength, ref TokenPrivilegePair previousState, out int returnLength);
    [DllImport("advapi32.dll", EntryPoint = "AdjustTokenPrivileges", SetLastError = true)] static extern bool RestoreTokenPrivileges(IntPtr tokenHandle, bool disableAll, ref TokenPrivilegePair newState, int bufferLength, IntPtr previousState, IntPtr returnLength);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnQueryInterface(IntPtr p, ref Guid riid, out IntPtr ppv);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnSetIDList(IntPtr p, IntPtr pidl);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnSetValue(IntPtr p, IntPtr key, IntPtr propvar);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnCommitStore(IntPtr p);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnSaveFile(IntPtr p, IntPtr pszFileName, int fRemember);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnLoadFile(IntPtr p, IntPtr pszFileName, uint dwMode);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetValue(IntPtr p, IntPtr key, IntPtr propvar);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetIconLocation(IntPtr p, IntPtr pszIconPath, int cch, out int piIcon);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnSetIconLocation(IntPtr p, [MarshalAs(UnmanagedType.LPWStr)] string iconPath, int iIcon);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetFlags(IntPtr p, out uint flags);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnSetFlags(IntPtr p, uint flags);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnPersistStreamSave(IntPtr p, IntPtr stream, int clearDirty);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnStreamSeek(IntPtr p, long offset, uint origin, out long position);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnStreamRead(IntPtr p, [Out] byte[] data, uint count, out uint read);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnSetLinkText(IntPtr p, [MarshalAs(UnmanagedType.LPWStr)] string text);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetLinkText(IntPtr p, IntPtr buffer, int cch);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetLinkPath(IntPtr p, IntPtr buffer, int cch, IntPtr findData, uint flags);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetLinkNumber(IntPtr p, out int value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetChildName(IntPtr p, Variant child, [MarshalAs(UnmanagedType.BStr)] out string name);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetChildState(IntPtr p, Variant child, out Variant state);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnSetLinkNumber(IntPtr p, int value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnEnumObjects(IntPtr p, IntPtr hwnd, uint flags, out IntPtr children);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnEnumNext(IntPtr p, uint count, out IntPtr child, out uint fetched);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetNameOfChild(IntPtr p, IntPtr child, uint flags, IntPtr strret);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetPropertyOfChild(IntPtr p, IntPtr child, ref PropertyKey key, IntPtr variant);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetIDList(IntPtr p, out IntPtr pidl);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnEnumPins(IntPtr p, out IntPtr pins);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FnGetPropertyText(IntPtr p, ref PropertyKey key, out IntPtr text);
    [StructLayout(LayoutKind.Sequential)] struct PropertyKey {
        public Guid FormatId; public uint PropertyId;
        public PropertyKey(Guid formatId, uint propertyId) { FormatId = formatId; PropertyId = propertyId; }
    }
    [StructLayout(LayoutKind.Sequential, Pack = 4)] struct TokenPrivilegePair { public int Count; public long FirstLuid; public int FirstAttributes; public long SecondLuid; public int SecondAttributes; }
    [StructLayout(LayoutKind.Sequential)] struct UnicodeString { public ushort Length, MaximumLength; public IntPtr Buffer; }
    [StructLayout(LayoutKind.Sequential)] struct ObjectAttributes { public int Length; public IntPtr RootDirectory, ObjectName; public uint Attributes; public IntPtr SecurityDescriptor, SecurityQualityOfService; }
    [StructLayout(LayoutKind.Sequential)] struct Variant { public ushort Type, Reserved1, Reserved2, Reserved3; public IntPtr Value, Record; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct ShellFileInfo { public IntPtr Icon; public int IconIndex; public uint Attributes; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string DisplayName; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string TypeName; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct StartupInfo { public int Size; public string Reserved, Desktop, Title; public int X, Y, Width, Height, WidthChars, HeightChars, FillAttribute, Flags; public short ShowWindow, ReservedSize; public IntPtr ReservedData, StandardInput, StandardOutput, StandardError; }
    [StructLayout(LayoutKind.Sequential)] struct ProcessInformation { public IntPtr Process, Thread; public int ProcessId, ThreadId; }
    static readonly Guid CLSID_TaskbandPin      = new Guid("90AA3A4E-1CBA-4233-B8BB-535773D48449");
    static readonly Guid IID_IPinnedList3       = new Guid("0DD79AE2-D156-45D4-9EEB-3B549769E940");
    static readonly Guid IID_IAccessible        = new Guid("618736E0-3C3D-11CF-810C-00AA00389B71");
    static readonly Guid IID_IShellItem2        = new Guid("7E9FB0D3-919F-4307-AB2E-9B1860310C93");
    static readonly Guid CLSID_ShellLink        = new Guid("00021401-0000-0000-C000-000000000046");
    static readonly Guid IID_IShellLinkW        = new Guid("000214F9-0000-0000-C000-000000000046");
    static readonly Guid IID_IShellLinkDataList = new Guid("45E2B4AE-B1C3-11D0-B92F-00A0C90312E1");
    static readonly Guid IID_IPropertyStore     = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
    static readonly Guid IID_IPersistFile       = new Guid("0000010B-0000-0000-C000-000000000046");
    static readonly Guid IID_IPersistStream     = new Guid("00000109-0000-0000-C000-000000000046");
    static readonly Guid FMTID_AppUserModel     = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
    static readonly Guid CLSID_UsersFilesFolder = new Guid("59031A47-3F72-44A7-89C5-5595FE6B30EE");
    static readonly Guid CLSID_UserPinnedFolder = new Guid("1F3427C8-5C10-4210-AA03-2EE45287D668");
    static readonly Guid CLSID_AppsFolder       = new Guid("4234D49B-0245-4DF3-B780-3893943456E1");
    static readonly Guid FMTID_ApplicationTile  = new Guid("86D40B4D-9069-443C-819A-2A54090DCCEC");
    static readonly Guid IID_IShellFolder2      = new Guid("93F2F68C-1D1B-11D3-A30E-00C04F79ABD1");
    static readonly PropertyKey PKEY_Link_TargetParsingPath = new PropertyKey(new Guid("B9B4B3FC-2B51-4A42-B5D8-324146AFCF25"), 2);
    static readonly IntPtr HKEY_USERS = new IntPtr(unchecked((int)0x80000003));
    static IntPtr CreateShellLink() {
        Guid cls = CLSID_ShellLink, iid = IID_IShellLinkW; IntPtr link;
        return CoCreateInstance(ref cls, IntPtr.Zero, 1, ref iid, out link) == 0 ? link : IntPtr.Zero;
    }
    static IntPtr AllocPropertyKey() {
        byte[] propertyKeyBytes = new byte[20];
        Array.Copy(FMTID_AppUserModel.ToByteArray(), 0, propertyKeyBytes, 0, 16);
        propertyKeyBytes[16] = 5;
        IntPtr propertyKeyPtr = Marshal.AllocCoTaskMem(20);
        Marshal.Copy(propertyKeyBytes, 0, propertyKeyPtr, 20);
        return propertyKeyPtr;
    }
    static bool WriteAumidToStore(IntPtr psl, IntPtr vtLink, string aumid) {
        Guid iid = IID_IPropertyStore; IntPtr pps;
        if (Vtbl<FnQueryInterface>(vtLink, 0)(psl, ref iid, out pps) != 0) return false;
        try {
            IntPtr pkPtr = AllocPropertyKey();
            IntPtr pvPtr = Marshal.AllocCoTaskMem(24);
            for (int i = 0; i < 24; i++) Marshal.WriteByte(pvPtr, i, 0);
            Marshal.WriteInt16(pvPtr, 0, 31);
            IntPtr strPtr = Marshal.StringToCoTaskMemUni(aumid);
            Marshal.WriteIntPtr(pvPtr, 8, strPtr);
            try {
                IntPtr vt = Marshal.ReadIntPtr(pps);
                return Vtbl<FnSetValue>(vt, 6)(pps, pkPtr, pvPtr) >= 0 && Vtbl<FnCommitStore>(vt, 7)(pps) >= 0;
            } finally { Marshal.FreeCoTaskMem(strPtr); Marshal.FreeCoTaskMem(pvPtr); Marshal.FreeCoTaskMem(pkPtr); }
        } finally { Release(pps); }
    }
    static bool PersistLoad(IntPtr psl, IntPtr vtLink, string lnkPath) { return PersistFile(psl, vtLink, lnkPath, false, 0); }
    static bool PersistLoadWritable(IntPtr psl, IntPtr vtLink, string lnkPath) { return PersistFile(psl, vtLink, lnkPath, false, 2); }
    static bool PersistSave(IntPtr psl, IntPtr vtLink, string lnkPath) { return PersistFile(psl, vtLink, lnkPath, true, 0); }
    static bool PersistFile(IntPtr psl, IntPtr vtLink, string lnkPath, bool save, uint loadMode) {
        Guid iid = IID_IPersistFile; IntPtr ppf;
        if (Vtbl<FnQueryInterface>(vtLink, 0)(psl, ref iid, out ppf) != 0) return false;
        try {
            IntPtr pathPtr = Marshal.StringToCoTaskMemUni(lnkPath);
            try { return (save ? Slot<FnSaveFile>(ppf, 6)(ppf, pathPtr, 1) : Slot<FnLoadFile>(ppf, 5)(ppf, pathPtr, loadMode)) == 0; }
            finally { Marshal.FreeCoTaskMem(pathPtr); }
        } finally { Release(ppf); }
    }
    static bool IsBlock(byte[] item, int pos, int cb) {
        if (pos + 8 > cb) return false;
        int size = BitConverter.ToUInt16(item, pos);
        return size >= 8 && pos + size <= cb && BitConverter.ToUInt16(item, pos + 6) == 0xBEEF;
    }
    static int FirstBlock(byte[] item, int cb) {
        if (cb < 12) return 0;
        int first = BitConverter.ToUInt16(item, cb - 2);
        if (first < 4 || first >= cb) return 0;
        int pos = first;
        while (pos < cb && IsBlock(item, pos, cb)) pos += BitConverter.ToUInt16(item, pos);
        return pos == cb ? first : 0;
    }
    static void Put16(byte[] data, int pos, int value) { data[pos] = (byte)value; data[pos + 1] = (byte)(value >> 8); }
    static byte[] InjectBeef001D(byte[] item, string appId) {
        int cb = BitConverter.ToUInt16(item, 0);
        if (cb < 4 || cb > item.Length) return null;
        byte[] nameBytes = System.Text.Encoding.Unicode.GetBytes(appId + "\0");
        int blockCb = 12 + nameBytes.Length, newCb = cb + blockCb, first = FirstBlock(item, cb);
        if (first == 0) first = cb;
        if (newCb > 0xFFFF) return null;
        byte[] result = new byte[newCb];
        Array.Copy(item, 0, result, 0, cb);
        Put16(result, cb, blockCb);
        Array.Copy(BitConverter.GetBytes(0xBEEF001Du), 0, result, cb + 4, 4);
        Put16(result, cb + 8, 2);
        Array.Copy(nameBytes, 0, result, cb + 10, nameBytes.Length);
        Put16(result, newCb - 2, first);
        Put16(result, 0, newCb);
        return result;
    }
    static byte[] RepairItem(byte[] item) {
        int cb = item.Length;
        if (cb < 12) return null;
        int first = BitConverter.ToUInt16(item, cb - 2);
        if (first < 4 || first >= cb) return null;
        List<int> starts = new List<int>(), sizes = new List<int>();
        bool changed = false;
        int pos = first;
        while (pos < cb) {
            if (IsBlock(item, pos, cb)) { starts.Add(pos); sizes.Add(BitConverter.ToUInt16(item, pos)); pos += BitConverter.ToUInt16(item, pos); }
            else if (starts.Count > 0 && pos + 2 <= cb && BitConverter.ToUInt16(item, pos) == first && (pos + 2 == cb || IsBlock(item, pos + 2, cb))) { sizes[sizes.Count - 1] += 2; pos += 2; changed = true; }
            else return null;
        }
        if (!changed) return null;
        List<string> seen = new List<string>();
        System.IO.MemoryStream ms = new System.IO.MemoryStream();
        ms.Write(item, 0, first);
        List<int> written = new List<int>();
        for (int i = 0; i < starts.Count; i++) {
            string content = sizes[i] + ":" + Convert.ToBase64String(item, starts[i] + 2, sizes[i] - 4);
            if (seen.Contains(content)) continue;
            seen.Add(content);
            written.Add((int)ms.Length); written.Add(sizes[i]);
            ms.Write(item, starts[i], sizes[i]);
        }
        byte[] result = ms.ToArray();
        for (int i = 0; i < written.Count; i += 2) Put16(result, written[i], written[i + 1]);
        Put16(result, 0, result.Length);
        return result;
    }
    static byte[] WithoutBlock(byte[] item, uint signature) {
        int cb = item.Length, first = FirstBlock(item, cb);
        if (first == 0) return item;
        System.IO.MemoryStream ms = new System.IO.MemoryStream();
        ms.Write(item, 0, first);
        for (int pos = first; pos < cb; pos += BitConverter.ToUInt16(item, pos)) {
            if (BitConverter.ToUInt32(item, pos + 4) != signature) ms.Write(item, pos, BitConverter.ToUInt16(item, pos));
        }
        byte[] result = ms.ToArray();
        Put16(result, 0, result.Length);
        return result;
    }
    static int FindBlock(byte[] item, uint signature) {
        int cb = item.Length, first = FirstBlock(item, cb);
        for (int pos = first; first != 0 && pos < cb; pos += BitConverter.ToUInt16(item, pos)) {
            if (BitConverter.ToUInt32(item, pos + 4) == signature) return pos;
        }
        return -1;
    }
    static string ItemAppId(byte[] item) {
        int pos = FindBlock(item, 0xBEEF001D);
        if (pos < 0) return "";
        int end = pos + BitConverter.ToUInt16(item, pos);
        if (end < pos + 12) return "";
        int stop = pos + 10;
        while (stop + 1 < end && (item[stop] != 0 || item[stop + 1] != 0)) stop += 2;
        return System.Text.Encoding.Unicode.GetString(item, pos + 10, stop - pos - 10);
    }
    static int LastItemOffset(byte[] entry) {
        int pos = 5, last = 0;
        while (pos + 2 <= entry.Length) {
            int size = BitConverter.ToUInt16(entry, pos);
            if (size == 0) break;
            if (size < 2 || pos + size > entry.Length) return 0;
            last = pos; pos += size;
        }
        return last;
    }
    static byte[] LastItem(byte[] entry, int last, out bool repaired) {
        byte[] item = new byte[BitConverter.ToUInt16(entry, last)];
        Array.Copy(entry, last, item, 0, item.Length);
        byte[] repairedItem = RepairItem(item);
        repaired = repairedItem != null;
        return repaired ? repairedItem : item;
    }
    static byte[] WithLastItem(byte[] entry, int last, byte[] item) {
        int pidlSize = (last - 5) + item.Length + 2;
        byte[] result = new byte[5 + pidlSize];
        Array.Copy(entry, 0, result, 0, last);
        Array.Copy(BitConverter.GetBytes((uint)pidlSize), 0, result, 1, 4);
        Array.Copy(item, 0, result, last, item.Length);
        return result;
    }
    public static string GetEntryAppId(byte[] entry) {
        int last = LastItemOffset(entry);
        bool repaired;
        return last == 0 ? "" : ItemAppId(LastItem(entry, last, out repaired));
    }
    public static bool IsRetiredEntry(byte[] entry) {
        int last = LastItemOffset(entry);
        bool repaired;
        return last != 0 && FindBlock(LastItem(entry, last, out repaired), 0xBEEF002C) >= 0;
    }
    public static byte[] FixEntry(byte[] entry, string appId) {
        int last = LastItemOffset(entry);
        if (last == 0) return null;
        bool changed;
        byte[] item = LastItem(entry, last, out changed);
        if (!string.IsNullOrEmpty(appId) && !string.Equals(ItemAppId(item), appId, StringComparison.OrdinalIgnoreCase)) {
            byte[] injected = InjectBeef001D(WithoutBlock(item, 0xBEEF001D), appId);
            if (injected != null) { item = injected; changed = true; }
        }
        return changed ? WithLastItem(entry, last, item) : null;
    }
    static IntPtr EntryPidl(byte[] entry) {
        if (entry == null || entry.Length < 7) return IntPtr.Zero;
        int size = (int)BitConverter.ToUInt32(entry, 1);
        if (size < 2 || 5 + size > entry.Length) return IntPtr.Zero;
        IntPtr pidl = Marshal.AllocCoTaskMem(size + 2);
        Marshal.Copy(entry, 5, pidl, size);
        Marshal.WriteInt16(pidl, size, 0);
        if (entry[0] == 0) return pidl;
        IntPtr root = IntPtr.Zero;
        try {
            if (SHGetSpecialFolderLocation(IntPtr.Zero, entry[0], out root) != 0) return IntPtr.Zero;
            return ILCombine(root, pidl);
        } finally {
            Marshal.FreeCoTaskMem(pidl);
            if (root != IntPtr.Zero) ILFree(root);
        }
    }
    public static bool IsProfileRelativeEntry(byte[] entry) {
        if (entry == null || entry.Length < 25 || entry[0] != 0 || BitConverter.ToUInt16(entry, 5) < 20 || entry[7] != 0x1F) return false;
        byte[] rootGuid = new byte[16];
        Array.Copy(entry, 9, rootGuid, 0, 16);
        Guid root = new Guid(rootGuid);
        return root == CLSID_UsersFilesFolder || root == CLSID_UserPinnedFolder;
    }
    public static string GetEntryPath(byte[] entry) {
        IntPtr pidl = EntryPidl(entry);
        if (pidl == IntPtr.Zero) return "";
        try {
            System.Text.StringBuilder path = new System.Text.StringBuilder(1024);
            return SHGetPathFromIDListW(pidl, path) ? path.ToString() : "";
        } finally { ILFree(pidl); }
    }
    public static string GetTargetAppId(string lnkPath) {
        return RunOnSTA<string>(delegate() {
            IntPtr link = CreateShellLink(), pidl = IntPtr.Zero, item = IntPtr.Zero, appId; Guid iid = IID_IShellItem2;
            PropertyKey key = new PropertyKey(FMTID_AppUserModel, 5);
            try {
                if (link == IntPtr.Zero || !PersistLoad(link, Marshal.ReadIntPtr(link), lnkPath) || Slot<FnGetIDList>(link, 4)(link, out pidl) != 0 || pidl == IntPtr.Zero) return "";
                if (SHCreateItemFromIDList(pidl, ref iid, out item) != 0 || Slot<FnGetPropertyText>(item, 17)(item, ref key, out appId) != 0 || appId == IntPtr.Zero) return "";
                return TakeString(appId);
            } finally {
                if (item != IntPtr.Zero) Release(item);
                if (pidl != IntPtr.Zero) ILFree(pidl);
                if (link != IntPtr.Zero) Release(link);
            }
        });
    }
    public static string GetAliasAumid(string path) {
        using (Microsoft.Win32.SafeHandles.SafeFileHandle handle = CreateFileW(path, 0, 7, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero)) {
            byte[] data = new byte[16384];
            uint size;
            if (handle.IsInvalid || !DeviceIoControl(handle, 0x000900A8, IntPtr.Zero, 0, data, (uint)data.Length, out size, IntPtr.Zero)) return "";
            if (size <= 12 || BitConverter.ToUInt32(data, 0) != 0x8000001B) return "";
            string[] fields = System.Text.Encoding.Unicode.GetString(data, 12, (int)size - 12).Split('\0');
            return fields.Length > 1 ? fields[1] : "";
        }
    }
    public static string GetIconLocation(string path) {
        if (path.EndsWith(".url", StringComparison.OrdinalIgnoreCase) || path.EndsWith(".website", StringComparison.OrdinalIgnoreCase)) {
            string iconFile = ReadInternetShortcut(path, "IconFile"); int index;
            if (int.TryParse(ReadInternetShortcut(path, "IconIndex"), out index) && System.IO.File.Exists(IconFilePath(iconFile))) return iconFile + "," + index;
        }
        return RunOnSTA<string>(delegate() {
            ShellFileInfo info = new ShellFileInfo();
            if (SHGetFileInfoW(path, 0, ref info, (uint)Marshal.SizeOf(typeof(ShellFileInfo)), 0x1000) == IntPtr.Zero || string.IsNullOrEmpty(info.DisplayName)) return "";
            return info.DisplayName + "," + info.IconIndex;
        });
    }
    public static bool IsConsoleProgram(string path) {
        ShellFileInfo info = new ShellFileInfo();
        long type = SHGetFileInfoW(path, 0, ref info, (uint)Marshal.SizeOf(typeof(ShellFileInfo)), 0x2000).ToInt64();
        return type == 0x4550;
    }
    static string ReadInternetShortcut(string path, string valueName) {
        System.Text.StringBuilder text = new System.Text.StringBuilder(2048);
        GetPrivateProfileStringW("InternetShortcut", valueName, "", text, (uint)text.Capacity, path);
        return text.ToString();
    }
    static string IconFilePath(string iconFile) {
        string path = Environment.ExpandEnvironmentVariables(iconFile);
        int colon = path.LastIndexOf(':');
        return colon > 2 ? path.Substring(0, colon) : path;
    }
    public static bool WriteInPlace(string path, byte[] content) {
        byte[] current = System.IO.File.ReadAllBytes(path);
        if (BytesEqual(current, WithAccessTimeOf(content, current))) return false;
        System.IO.FileAttributes attributes = System.IO.File.GetAttributes(path);
        if ((attributes & System.IO.FileAttributes.ReadOnly) != 0) System.IO.File.SetAttributes(path, attributes & ~System.IO.FileAttributes.ReadOnly);
        using (System.IO.FileStream fs = new System.IO.FileStream(path, System.IO.FileMode.Open, System.IO.FileAccess.Write, System.IO.FileShare.Read)) {
            fs.Write(content, 0, content.Length);
            fs.SetLength(content.Length);
        }
        return true;
    }
    static byte[] WithAccessTimeOf(byte[] content, byte[] other) {
        if (content.Length != other.Length || content.Length < 0x4E || BitConverter.ToUInt32(content, 0) != 0x4C) return content;
        byte[] result = (byte[])content.Clone();
        Array.Copy(other, 0x24, result, 0x24, 8);
        if ((BitConverter.ToUInt32(content, 0x14) & 1) == 0) return result;
        int end = Math.Min(content.Length, 0x4E + BitConverter.ToUInt16(content, 0x4C));
        for (int pos = 0x4E, cb; pos + 2 <= end && (cb = BitConverter.ToUInt16(content, pos)) >= 2 && pos + cb <= end; pos += cb) {
            byte[] item = new byte[cb];
            Array.Copy(content, pos, item, 0, cb);
            int block = FindBlock(item, 0xBEEF0004);
            if (block >= 0 && block + 16 <= cb) Array.Copy(other, pos + block + 12, result, pos + block + 12, 4);
        }
        return result;
    }
    static byte[] ReadStream(string streamPath) {
        using (Microsoft.Win32.SafeHandles.SafeFileHandle handle = CreateFileW(streamPath, 0x80000000, 1, IntPtr.Zero, 3, 0x80, IntPtr.Zero)) {
            if (handle.IsInvalid) return null;
            using (System.IO.FileStream fs = new System.IO.FileStream(handle, System.IO.FileAccess.Read)) {
                byte[] data = new byte[fs.Length];
                int offset = 0;
                while (offset < data.Length) { int read = fs.Read(data, offset, data.Length - offset); if (read <= 0) break; offset += read; }
                return data;
            }
        }
    }
    static bool WriteStream(string streamPath, byte[] data) {
        using (Microsoft.Win32.SafeHandles.SafeFileHandle handle = CreateFileW(streamPath, 0x40000000, 0, IntPtr.Zero, 2, 0x80, IntPtr.Zero)) {
            if (handle.IsInvalid) return false;
            using (System.IO.FileStream fs = new System.IO.FileStream(handle, System.IO.FileAccess.Write)) fs.Write(data, 0, data.Length);
        }
        return true;
    }
    public static bool EmbedStreamIcon(string lnkPath) {
        return RunOnSTA<bool>(delegate() {
            IntPtr psl = CreateShellLink();
            if (psl == IntPtr.Zero) return false;
            IntPtr vtLink = Marshal.ReadIntPtr(psl);
            try {
                if (!PersistLoad(psl, vtLink, lnkPath)) return false;
                IntPtr buffer = Marshal.AllocCoTaskMem(2048 * 2);
                string location; int index;
                try {
                    if (Vtbl<FnGetIconLocation>(vtLink, 16)(psl, buffer, 2048, out index) != 0) return false;
                    location = Environment.ExpandEnvironmentVariables(Marshal.PtrToStringUni(buffer) ?? "");
                } finally { Marshal.FreeCoTaskMem(buffer); }
                int colon = location.LastIndexOf(':');
                if (colon <= 2 || location.IndexOfAny(new char[] { '\\', '/' }, colon) >= 0) return false;
                if (string.Equals(location.Substring(0, colon), lnkPath, StringComparison.OrdinalIgnoreCase)) return false;
                byte[] icon = ReadStream(location);
                if (icon == null || icon.Length == 0) icon = ReadStream(lnkPath + location.Substring(colon));
                if (icon == null || icon.Length == 0) return false;
                uint hash = 2166136261;
                foreach (byte b in icon) { hash ^= b; hash *= 16777619; }
                string ownLocation = lnkPath + ":icon-" + hash.ToString("X8") + ".ico";
                if (Vtbl<FnSetIconLocation>(vtLink, 17)(psl, ownLocation, index) != 0) return false;
                return PersistSave(psl, vtLink, lnkPath) && WriteStream(ownLocation, icon);
            } finally { Release(psl, vtLink); }
        });
    }
    static byte[] BuildBlobEntry(IntPtr pidl, string beef001dContent) {
        IntPtr lastPtr = ILFindLastID(pidl);
        if (lastPtr == IntPtr.Zero) return null;
        int prefixLen = (int)((long)lastPtr - (long)pidl);
        ushort lastCb = (ushort)Marshal.ReadInt16(lastPtr);
        if (lastCb < 4) return null;
        byte[] lastItem = new byte[lastCb];
        Marshal.Copy(lastPtr, lastItem, 0, lastCb);
        byte[] patched = InjectBeef001D(lastItem, beef001dContent);
        if (patched == null) return null;
        int newPidlLen = prefixLen + patched.Length + 2;
        byte[] result = new byte[1 + 4 + newPidlLen];
        Array.Copy(BitConverter.GetBytes((uint)newPidlLen), 0, result, 1, 4);
        Marshal.Copy(pidl, result, 5, prefixLen);
        Array.Copy(patched, 0, result, 5 + prefixLen, patched.Length);
        return result;
    }
    static byte[] RootItem(Guid folder) {
        byte[] item = new byte[20];
        item[0] = 20; item[2] = 0x1F; item[3] = 0x80;
        Array.Copy(folder.ToByteArray(), 0, item, 4, 16);
        return item;
    }
    public static byte[] GetPinEntry(string lnkPath, string appId, bool relativeToProfile) {
        return RunOnSTA<byte[]>(delegate() {
            IntPtr pinnedFolder = ILCreateFromPathW(System.IO.Path.GetDirectoryName(System.IO.Path.GetDirectoryName(lnkPath))), shortcut = ILCreateFromPathW(lnkPath);
            IntPtr root = Marshal.AllocCoTaskMem(22), pidl = IntPtr.Zero;
            try {
                if (pinnedFolder == IntPtr.Zero || shortcut == IntPtr.Zero) return null;
                if (!relativeToProfile) return BuildBlobEntry(shortcut, appId);
                IntPtr relativePidl = ILFindChild(pinnedFolder, shortcut);
                if (relativePidl == IntPtr.Zero) return null;
                Marshal.Copy(RootItem(CLSID_UserPinnedFolder), 0, root, 20);
                Marshal.WriteInt16(root, 20, 0);
                pidl = ILCombine(root, relativePidl);
                return pidl == IntPtr.Zero ? null : BuildBlobEntry(pidl, appId);
            } finally {
                Marshal.FreeCoTaskMem(root);
                foreach (IntPtr item in new IntPtr[] { pidl, shortcut, pinnedFolder }) if (item != IntPtr.Zero) ILFree(item);
            }
        });
    }
    public static int CountPinnedItems() {
        return RunOnSTA<int>(delegate() {
            Guid cls = CLSID_TaskbandPin, iid = IID_IPinnedList3; IntPtr pinnedList, pins = IntPtr.Zero;
            if (CoCreateInstance(ref cls, IntPtr.Zero, 0x17, ref iid, out pinnedList) != 0) return -1;
            try {
                if (Slot<FnEnumPins>(pinnedList, 3)(pinnedList, out pins) != 0 || pins == IntPtr.Zero) return -1;
                int count = 0; IntPtr pidl; uint fetched;
                while (Slot<FnEnumNext>(pins, 3)(pins, 1, out pidl, out fetched) == 0 && pidl != IntPtr.Zero) { ILFree(pidl); count++; }
                return count;
            } finally {
                if (pins != IntPtr.Zero) Release(pins);
                Release(pinnedList);
            }
        });
    }
    public static bool WaitForTaskbarReading() {
        IntPtr pinnedItemsBand = FindPinnedItemsBand(), answer;
        return pinnedItemsBand != IntPtr.Zero && SendMessageTimeout(pinnedItemsBand, 0x446, IntPtr.Zero, IntPtr.Zero, 0x000A, 5000, out answer) != IntPtr.Zero;
    }
    static readonly List<string> _newButtonNames = new List<string>();
    public static void RememberNewButtons(string[] lnkPaths) {
        foreach (string lnkPath in lnkPaths) { string name = GetShellDisplayName(lnkPath); if (!_newButtonNames.Contains(name)) _newButtonNames.Add(name); }
    }
    public static void WaitForNewButtons() {
        if (_newButtonNames.Count > 0 && WaitForTaskbarReading()) RunOnSTA<bool>(delegate() {
            Guid iid = IID_IAccessible; IntPtr buttons;
            if (AccessibleObjectFromWindow(FindWindowEx(FindPinnedItemsBand(), IntPtr.Zero, "MSTaskListWClass", null), 0xFFFFFFFC, ref iid, out buttons) != 0) return false;
            System.Diagnostics.Stopwatch elapsed = System.Diagnostics.Stopwatch.StartNew();
            try { while (IsNewButtonUnavailable(buttons) && elapsed.ElapsedMilliseconds < 1000 && DwmFlush() == 0) { } } finally { Release(buttons); }
            return true;
        });
        _newButtonNames.Clear();
    }
    static bool IsNewButtonUnavailable(IntPtr buttons) {
        int count; Variant child = new Variant(), state; string name;
        List<string> names = new List<string>(_newButtonNames);
        if (Slot<FnGetLinkNumber>(buttons, 8)(buttons, out count) != 0) return false;
        child.Type = 3;
        for (int i = count; i > 0 && names.Count > 0; i--) {
            child.Value = new IntPtr(i);
            if (Slot<FnGetChildName>(buttons, 10)(buttons, child, out name) != 0 || !names.Remove(name)) continue;
            if (Slot<FnGetChildState>(buttons, 14)(buttons, child, out state) == 0 && ((int)state.Value.ToInt64() & 1) != 0) return true;
        }
        return false;
    }
    static IntPtr _mutexHandle = IntPtr.Zero;
    public static bool AcquirePinMutex(int timeoutMs) {
        IntPtr mutexHandle = CreateMutexExW(IntPtr.Zero, "TaskbarPinListMutex", 0, 0x001F0001);
        if (mutexHandle == IntPtr.Zero) return false;
        uint waitResult = WaitForSingleObject(mutexHandle, (uint)timeoutMs);
        if (waitResult == 0 || waitResult == 0x80) { _mutexHandle = mutexHandle; return true; }
        CloseHandle(mutexHandle);
        return false;
    }
    public static void ReleasePinMutex() {
        if (_mutexHandle == IntPtr.Zero) return;
        ReleaseMutex(_mutexHandle); CloseHandle(_mutexHandle); _mutexHandle = IntPtr.Zero;
    }
    public static int LoadUserHive(string name, string file) { return CallWithHivePrivileges(name, file); }
    public static int UnloadUserHive(string name) { return CallWithHivePrivileges(name, null); }
    static int CallWithHivePrivileges(string name, string file) {
        IntPtr token;
        if (!OpenProcessToken(GetCurrentProcess(), 0x0028, out token)) return Marshal.GetLastWin32Error();
        try {
            TokenPrivilegePair wanted = new TokenPrivilegePair(), previous = new TokenPrivilegePair();
            wanted.Count = 2;
            wanted.FirstAttributes = wanted.SecondAttributes = 2;
            if (!LookupPrivilegeValueW(null, "SeBackupPrivilege", out wanted.FirstLuid) || !LookupPrivilegeValueW(null, "SeRestorePrivilege", out wanted.SecondLuid)) return Marshal.GetLastWin32Error();
            int previousSize;
            if (!AdjustTokenPrivileges(token, false, ref wanted, Marshal.SizeOf(typeof(TokenPrivilegePair)), ref previous, out previousSize)) return Marshal.GetLastWin32Error();
            int error = Marshal.GetLastWin32Error();
            try {
                if (error != 0) return error;
                return file != null ? RegLoadKeyW(HKEY_USERS, name, file) : UnloadHive(name);
            } finally { RestoreTokenPrivileges(token, false, ref previous, 0, IntPtr.Zero, IntPtr.Zero); }
        } finally { CloseHandle(token); }
    }
    static int UnloadHive(string name) {
        UnicodeString path = new UnicodeString(); ObjectAttributes key = new ObjectAttributes();
        path.Buffer = Marshal.StringToHGlobalUni("\\Registry\\User\\" + name);
        path.Length = path.MaximumLength = (ushort)(("\\Registry\\User\\".Length + name.Length) * 2);
        key.Length = Marshal.SizeOf(typeof(ObjectAttributes)); key.Attributes = 0x40;
        key.ObjectName = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(UnicodeString)));
        try {
            Marshal.StructureToPtr(path, key.ObjectName, false);
            using (ManualResetEvent unloaded = new ManualResetEvent(false)) return RtlNtStatusToDosError(NtUnloadKeyEx(ref key, unloaded.SafeWaitHandle));
        } finally { Marshal.FreeHGlobal(key.ObjectName); Marshal.FreeHGlobal(path.Buffer); }
    }
    public static void WaitForHives(int timeoutMs) {
        using (AutoResetEvent changed = new AutoResetEvent(false)) {
            RegNotifyChangeKeyValue(HKEY_USERS, false, 1, changed.SafeWaitHandle, true);
            changed.WaitOne(timeoutMs, false);
        }
    }
    static readonly List<IntPtr> _sessionProcesses = new List<IntPtr>();
    public static void WaitForSessions() {
        System.Diagnostics.Stopwatch elapsed = System.Diagnostics.Stopwatch.StartNew();
        foreach (IntPtr process in _sessionProcesses) { WaitForSingleObject(process, (uint)Math.Max(0, 15000 - elapsed.ElapsedMilliseconds)); CloseHandle(process); }
        _sessionProcesses.Clear();
    }
    public static int StartInSession(int sessionId, string commandLine) {
        IntPtr token, environment = IntPtr.Zero;
        if (!WTSQueryUserToken(sessionId, out token)) return Marshal.GetLastWin32Error();
        try {
            if (!CreateEnvironmentBlock(out environment, token, false)) return Marshal.GetLastWin32Error();
            StartupInfo startup = new StartupInfo(); ProcessInformation process;
            startup.Size = Marshal.SizeOf(typeof(StartupInfo));
            startup.Desktop = "winsta0\\default";
            if (!CreateProcessAsUserW(token, null, new System.Text.StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, false, 0x08000400, environment, null, ref startup, out process)) return Marshal.GetLastWin32Error();
            CloseHandle(process.Thread); _sessionProcesses.Add(process.Process);
            return 0;
        } finally {
            if (environment != IntPtr.Zero) DestroyEnvironmentBlock(environment);
            CloseHandle(token);
        }
    }
    static byte[] BuildRecordFromPidl(IntPtr pidl) {
        Guid cls = CLSID_ShellLink, iid = IID_IShellLinkW;
        IntPtr link = IntPtr.Zero, dataList = IntPtr.Zero, persist = IntPtr.Zero, stream = IntPtr.Zero;
        try {
            RequireSuccess(CoCreateInstance(ref cls, IntPtr.Zero, 1, ref iid, out link));
            iid = IID_IShellLinkDataList;
            RequireSuccess(Slot<FnQueryInterface>(link, 0)(link, ref iid, out dataList));
            uint linkFlags;
            RequireSuccess(Slot<FnGetFlags>(dataList, 6)(dataList, out linkFlags));
            RequireSuccess(Slot<FnSetFlags>(dataList, 7)(dataList, linkFlags | 0x00800000));
            RequireSuccess(Slot<FnSetIDList>(link, 5)(link, pidl));
            iid = IID_IPersistStream;
            RequireSuccess(Slot<FnQueryInterface>(link, 0)(link, ref iid, out persist));
            RequireSuccess(CreateStreamOnHGlobal(IntPtr.Zero, true, out stream));
            RequireSuccess(Slot<FnPersistStreamSave>(persist, 6)(persist, stream, 1));
            long size, position; uint read;
            RequireSuccess(Slot<FnStreamSeek>(stream, 5)(stream, 0, 1, out size));
            RequireSuccess(Slot<FnStreamSeek>(stream, 5)(stream, 0, 0, out position));
            byte[] payload = new byte[size];
            RequireSuccess(Slot<FnStreamRead>(stream, 3)(stream, payload, (uint)size, out read));
            if (read != size) throw new InvalidOperationException("Incomplete ShellLink serialization.");
            byte[] record = new byte[4 + size];
            Array.Copy(BitConverter.GetBytes((uint)size), record, 4);
            Array.Copy(payload, 0, record, 4, payload.Length);
            return record;
        } finally {
            foreach (IntPtr comObject in new IntPtr[] { stream, persist, dataList, link }) if (comObject != IntPtr.Zero) Release(comObject);
        }
    }
    public static byte[] BuildResolveRecord(byte[] entry) {
        return RunOnSTA<byte[]>(delegate() {
            IntPtr pidl = EntryPidl(entry);
            if (pidl == IntPtr.Zero) throw new InvalidOperationException("Malformed Favorites entry.");
            try { return BuildRecordFromPidl(pidl); } finally { ILFree(pidl); }
        });
    }
    internal static bool IsWindowsRecord(byte[] record) {
        return record.Length >= 4 + 0x4C && BitConverter.ToUInt32(record, 4) == 0x4C && (BitConverter.ToUInt32(record, 24) & 0x00800001) == 0x00800001;
    }
    static void RequireSuccess(int hr) { if (hr < 0) Marshal.ThrowExceptionForHR(hr); }
    public static bool BytesEqual(byte[] left, byte[] right) {
        int leftLength = left == null ? 0 : left.Length, rightLength = right == null ? 0 : right.Length;
        if (leftLength != rightLength) return false;
        for (int i = 0; i < leftLength; i++) if (left[i] != right[i]) return false;
        return true;
    }
    static bool CreateShortcutFromPidl(IntPtr pidl, string lnkPath, string aumid) {
        IntPtr psl = CreateShellLink();
        if (psl == IntPtr.Zero) return false;
        IntPtr vtLink = Marshal.ReadIntPtr(psl);
        try {
            if (Vtbl<FnSetIDList>(vtLink, 5)(psl, pidl) < 0) return false;
            if (aumid != null && aumid.Length > 0 && !WriteAumidToStore(psl, vtLink, aumid)) return false;
            return PersistSave(psl, vtLink, lnkPath);
        } finally { Release(psl, vtLink); }
    }
    public static bool CreatePidlShortcut(string displayName, string lnkPath, string appUserModelId) {
        return RunOnSTA<bool>(delegate() {
            IntPtr pidl = ParseDisplayName(displayName);
            if (pidl == IntPtr.Zero) return false;
            try { return CreateShortcutFromPidl(pidl, lnkPath, appUserModelId); } finally { ILFree(pidl); }
        });
    }
    public static bool CreateAppShortcut(string aumid, string lnkPath) {
        return CreatePidlShortcut("shell:AppsFolder\\" + aumid, lnkPath, aumid);
    }
    public static bool CreatePackagedAppShortcut(string aumid, string lnkPath, string packageFullName, string installPath, string smallLogo) {
        System.IO.MemoryStream store = new System.IO.MemoryStream();
        WriteProperties(store, FMTID_AppUserModel, new object[] { 17, aumid.Substring(0, aumid.IndexOf('!')), 14, 1, 21, packageFullName, 5, aumid, 15, installPath });
        WriteProperties(store, FMTID_ApplicationTile, new object[] { 2, smallLogo });
        store.Write(new byte[4], 0, 4);
        byte[] header = new byte[] { 0, 0, 0, 0, 0, 0, 0x41, 0x50, 0x50, 0x53, 0, 0, 8, 0, 3, 0, 0, 0, 0, 0, 0, 0 };
        int itemSize = header.Length + (int)store.Length + 2;
        Put16(header, 0, itemSize); Put16(header, 4, itemSize - 6); Put16(header, 10, (int)store.Length);
        byte[] items = new byte[20 + itemSize + 2];
        RootItem(CLSID_AppsFolder).CopyTo(items, 0);
        header.CopyTo(items, 20);
        store.ToArray().CopyTo(items, 20 + header.Length);
        return RunOnSTA<bool>(delegate() {
            IntPtr pidl = Marshal.AllocCoTaskMem(items.Length);
            Marshal.Copy(items, 0, pidl, items.Length);
            try { return CreateShortcutFromPidl(pidl, lnkPath, aumid); } finally { Marshal.FreeCoTaskMem(pidl); }
        });
    }
    static void WriteProperties(System.IO.MemoryStream store, Guid formatId, object[] idsAndValues) {
        System.IO.MemoryStream properties = new System.IO.MemoryStream();
        for (int i = 0; i < idsAndValues.Length; i += 2) {
            string text = idsAndValues[i + 1] as string;
            byte[] value = text != null ? System.Text.Encoding.Unicode.GetBytes(text + "\0") : BitConverter.GetBytes((int)idsAndValues[i + 1]);
            int paddedSize = (value.Length + 3) & ~3;
            properties.Write(BitConverter.GetBytes(13 + (text != null ? 4 : 0) + paddedSize), 0, 4);
            properties.Write(BitConverter.GetBytes((int)idsAndValues[i]), 0, 4);
            properties.WriteByte(0);
            properties.Write(BitConverter.GetBytes(text != null ? 31 : 19), 0, 4);
            if (text != null) properties.Write(BitConverter.GetBytes(text.Length + 1), 0, 4);
            properties.Write(value, 0, value.Length);
            properties.Write(new byte[paddedSize - value.Length], 0, paddedSize - value.Length);
        }
        store.Write(BitConverter.GetBytes((int)properties.Length + 28), 0, 4);
        store.Write(new byte[] { 0x31, 0x53, 0x50, 0x53 }, 0, 4);
        store.Write(formatId.ToByteArray(), 0, 16);
        properties.WriteTo(store);
        store.Write(new byte[4], 0, 4);
    }
    public static string GetPackageText(string installPath, string packageName, string reference) {
        string resource = reference.Substring(reference.IndexOf(':') + 1);
        string root     = "ms-resource://" + packageName + "/";
        string[] names  = resource.StartsWith("//") && !resource.StartsWith("///") ? new string[] { "ms-resource:" + resource }
                                                                                  : new string[] { root + "Resources/" + resource.TrimStart('/'), root + resource.TrimStart('/') };
        List<string> files = new List<string>();
        try { files.AddRange(System.IO.Directory.GetFiles(System.IO.Path.Combine(installPath, "microsoft.system.package.metadata"), "*.pri")); } catch { }
        files.Add(System.IO.Path.Combine(installPath, "resources.pri"));
        System.Text.StringBuilder text = new System.Text.StringBuilder(512);
        foreach (string file in files) {
            foreach (string name in names) {
                if (SHLoadIndirectString("@{" + file + "?" + name + "}", text, (uint)text.Capacity, IntPtr.Zero) == 0) return text.ToString();
            }
        }
        return "";
    }
    public static bool CreateFileShortcut(string lnkPath, string targetPath, string arguments, string workingDirectory, string iconLocation) {
        return RunOnSTA<bool>(delegate() {
            IntPtr link = CreateShellLink();
            if (link == IntPtr.Zero) return false;
            try {
                string iconFile = iconLocation;
                int comma = iconFile.LastIndexOf(','), iconIndex = 0;
                if (comma > 0 && int.TryParse(iconFile.Substring(comma + 1), out iconIndex)) iconFile = iconFile.Substring(0, comma);
                return SetLinkText(link, 20, targetPath) && SetLinkText(link, 11, arguments) && SetLinkText(link, 9, workingDirectory)
                    && (iconFile.Length == 0 || Slot<FnSetIconLocation>(link, 17)(link, iconFile, iconIndex) >= 0)
                    && PersistSave(link, Marshal.ReadIntPtr(link), lnkPath);
            } finally { Release(link); }
        });
    }
    static bool SetLinkText(IntPtr link, int slot, string text) { return text.Length == 0 || Slot<FnSetLinkText>(link, slot)(link, text) >= 0; }
    public static string[] GetShortcutTarget(string lnkPath) {
        return RunOnSTA<string[]>(delegate() {
            string[] target = new string[] { "", "" };
            IntPtr link = CreateShellLink(), buffer = Marshal.AllocCoTaskMem(2 * 8192);
            try {
                if (link == IntPtr.Zero || !PersistLoad(link, Marshal.ReadIntPtr(link), lnkPath)) return target;
                if (Slot<FnGetLinkPath>(link, 3)(link, buffer, 8192, IntPtr.Zero, 0) == 0) target[0] = Marshal.PtrToStringUni(buffer) ?? "";
                if (target[0].Length == 0) target[0] = LinkItemName(link);
                if (Slot<FnGetLinkText>(link, 10)(link, buffer, 8192) == 0) target[1] = Marshal.PtrToStringUni(buffer) ?? "";
                return target;
            } finally {
                Marshal.FreeCoTaskMem(buffer);
                if (link != IntPtr.Zero) Release(link);
            }
        });
    }
    static string LinkItemName(IntPtr link) {
        IntPtr pidl, item; Guid iid = IID_IShellItem;
        if (Slot<FnGetIDList>(link, 4)(link, out pidl) != 0 || pidl == IntPtr.Zero) return "";
        try {
            if (SHCreateItemFromIDList(pidl, ref iid, out item) != 0) return "";
            try {
                string name = ItemDisplayName(item, 0x80028000);
                string appsFolder = "::" + CLSID_AppsFolder.ToString("B") + "\\";
                if (name.StartsWith(appsFolder, StringComparison.OrdinalIgnoreCase)) return name.Substring(appsFolder.Length);
                byte[] rootFolder = new byte[16];
                if (Marshal.ReadInt16(pidl) >= 20 && Marshal.ReadByte(pidl, 2) == 0x1F) Marshal.Copy(new IntPtr(pidl.ToInt64() + 4), rootFolder, 0, 16);
                return name.Length == 0 || name.IndexOf(':') >= 0 || new Guid(rootFolder) == CLSID_AppsFolder ? name : name + "\\" + ItemDisplayName(item, 0);
            } finally { Release(item); }
        } finally { ILFree(pidl); }
    }
    public static bool CopyUserSettings(string fromLnkPath, string toLnkPath) {
        return RunOnSTA<bool>(delegate() {
            IntPtr from = CreateShellLink(), to = CreateShellLink(), buffer = Marshal.AllocCoTaskMem(2 * 2048);
            try {
                if (from == IntPtr.Zero || to == IntPtr.Zero || !PersistLoad(from, Marshal.ReadIntPtr(from), fromLnkPath) || !PersistLoadWritable(to, Marshal.ReadIntPtr(to), toLnkPath)) return false;
                int number;
                if (Slot<FnGetIconLocation>(from, 16)(from, buffer, 2048, out number) == 0) {
                    string iconFile = Marshal.PtrToStringUni(buffer) ?? "";
                    if (iconFile.Length > 0 && System.IO.File.Exists(IconFilePath(iconFile))) Slot<FnSetIconLocation>(to, 17)(to, iconFile, number);
                }
                number = 0;
                if (Slot<FnGetLinkNumber>(from, 12)(from, out number) == 0 && (number & 0xFFFF) != 0) Slot<FnSetLinkNumber>(to, 13)(to, number & 0xFFFF);
                if (Slot<FnGetLinkNumber>(from, 14)(from, out number) == 0 && number != 1) Slot<FnSetLinkNumber>(to, 15)(to, number);
                uint fromFlags = LinkFlags(from, 0);
                if ((fromFlags & 0x2000) != 0) LinkFlags(to, 0x2000);
                return PersistSave(to, Marshal.ReadIntPtr(to), toLnkPath);
            } finally {
                Marshal.FreeCoTaskMem(buffer);
                if (from != IntPtr.Zero) Release(from);
                if (to != IntPtr.Zero) Release(to);
            }
        });
    }
    static uint LinkFlags(IntPtr link, uint flagsToAdd) {
        Guid iid = IID_IShellLinkDataList; IntPtr dataList; uint flags;
        if (Slot<FnQueryInterface>(link, 0)(link, ref iid, out dataList) != 0) return 0;
        try {
            if (Slot<FnGetFlags>(dataList, 6)(dataList, out flags) != 0) return 0;
            if (flagsToAdd != 0 && Slot<FnSetFlags>(dataList, 7)(dataList, flags | flagsToAdd) == 0) flags |= flagsToAdd;
            return flags;
        } finally { Release(dataList); }
    }
    public static string GetShellDisplayName(string path) {
        return RunOnSTA<string>(delegate() {
            IntPtr item = CreateItem(path);
            if (item == IntPtr.Zero) return "";
            try { return ItemDisplayName(item, 0); } finally { Release(item); }
        });
    }
    public static string GetEntryDisplayName(byte[] entry) {
        return RunOnSTA<string>(delegate() {
            IntPtr pidl = EntryPidl(entry), item;
            if (pidl == IntPtr.Zero) return "";
            Guid iid = IID_IShellItem;
            try {
                if (SHCreateItemFromIDList(pidl, ref iid, out item) != 0) return "";
                try { return ItemDisplayName(item, 0); } finally { Release(item); }
            } finally { ILFree(pidl); }
        });
    }
    public static AppEntry[] GetAppsFolderEntries() {
        return RunOnSTA<AppEntry[]>(delegate() {
            List<AppEntry> entries = new List<AppEntry>();
            Guid iid = IID_IShellFolder2;
            IntPtr folderPidl = ParseDisplayName("shell:AppsFolder"), folder, children, child;
            if (folderPidl == IntPtr.Zero) return entries.ToArray();
            int hr = SHBindToObject(IntPtr.Zero, folderPidl, IntPtr.Zero, ref iid, out folder);
            ILFree(folderPidl);
            if (hr != 0) return entries.ToArray();
            IntPtr buffer = Marshal.AllocCoTaskMem(600);
            try {
                if (Slot<FnEnumObjects>(folder, 4)(folder, IntPtr.Zero, 0x60, out children) != 0) return entries.ToArray();
                try {
                    FnEnumNext next = Slot<FnEnumNext>(children, 3);
                    uint fetched;
                    while (next(children, 1, out child, out fetched) == 0 && fetched == 1) {
                        try {
                            AppEntry entry = new AppEntry();
                            entry.Aumid             = ChildName(folder, child, 0x8001, buffer);
                            entry.DisplayName       = ChildName(folder, child, 0x0001, buffer);
                            entry.SearchName        = ToSearchName(entry.DisplayName);
                            entry.TargetParsingPath = ChildTarget(folder, child, buffer);
                            entries.Add(entry);
                        } finally { ILFree(child); }
                    }
                } finally { Release(children); }
            } finally { Marshal.FreeCoTaskMem(buffer); Release(folder); }
            return entries.ToArray();
        });
    }
    static string ChildName(IntPtr folder, IntPtr child, uint form, IntPtr strret) {
        IntPtr name;
        return Slot<FnGetNameOfChild>(folder, 11)(folder, child, form, strret) != 0 || StrRetToStrW(strret, child, out name) != 0 ? "" : TakeString(name);
    }
    static string ChildTarget(IntPtr folder, IntPtr child, IntPtr variant) {
        PropertyKey key = PKEY_Link_TargetParsingPath;
        for (int i = 0; i < 24; i++) Marshal.WriteByte(variant, i, 0);
        if (Slot<FnGetPropertyOfChild>(folder, 17)(folder, child, ref key, variant) != 0) return "";
        IntPtr text = Marshal.ReadIntPtr(variant, 8);
        string target = Marshal.ReadInt16(variant) == 8 && text != IntPtr.Zero ? Marshal.PtrToStringBSTR(text) : "";
        VariantClear(variant);
        return target;
    }
    public static AppEntry GetApplication(string aumid) {
        return RunOnSTA<AppEntry>(delegate() {
            IntPtr item = CreateItem("shell:AppsFolder\\" + aumid);
            if (item == IntPtr.Zero) return null;
            try {
                AppEntry entry = new AppEntry();
                entry.Aumid             = ItemDisplayName(item, 0x80018001);
                entry.DisplayName       = ItemDisplayName(item, 0);
                entry.SearchName        = ToSearchName(entry.DisplayName);
                entry.TargetParsingPath = ItemTarget(item);
                return entry;
            } finally { Release(item); }
        });
    }
    static string ItemTarget(IntPtr item) {
        Guid iid = IID_IShellItem2; IntPtr item2, target;
        if (Slot<FnQueryInterface>(item, 0)(item, ref iid, out item2) != 0) return "";
        try {
            PropertyKey key = PKEY_Link_TargetParsingPath;
            return Slot<FnGetPropertyText>(item2, 17)(item2, ref key, out target) == 0 && target != IntPtr.Zero ? TakeString(target) : "";
        } finally { Release(item2); }
    }
    public static string ToSearchName(string name) {
        bool isPlain = true;
        foreach (char c in name) if (c > '\u007F') { isPlain = false; break; }
        if (isPlain) return name;
        System.Text.StringBuilder plain = new System.Text.StringBuilder(name.Length);
        try {
            foreach (char c in name.Normalize(System.Text.NormalizationForm.FormD)) {
                if (c >= '\u0300' && c <= '\u036F') continue;
                if (c == '\u00A0' || c == '\u2007' || c == '\u202F') plain.Append(' ');
                else if (c == '\u2018' || c == '\u2019' || c == '\u02BC') plain.Append('\'');
                else if (c >= '\u2010' && c <= '\u2015') plain.Append('-');
                else plain.Append(c);
            }
            return plain.ToString().Normalize();
        } catch (ArgumentException) { return name; }
    }
    public static string GetAumid(string lnkPath) {
        return RunOnSTA<string>(delegate() {
            IntPtr psl = CreateShellLink();
            if (psl == IntPtr.Zero) return "";
            IntPtr vtLink = Marshal.ReadIntPtr(psl);
            try {
                if (!PersistLoad(psl, vtLink, lnkPath)) return "";
                Guid iidStore = IID_IPropertyStore; IntPtr pps;
                if (Vtbl<FnQueryInterface>(vtLink, 0)(psl, ref iidStore, out pps) != 0) return "";
                try {
                    IntPtr pkPtr = AllocPropertyKey();
                    IntPtr pvPtr = Marshal.AllocCoTaskMem(24);
                    for (int i = 0; i < 24; i++) Marshal.WriteByte(pvPtr, i, 0);
                    try {
                        if (Vtbl<FnGetValue>(Marshal.ReadIntPtr(pps), 5)(pps, pkPtr, pvPtr) != 0) return "";
                        if (Marshal.ReadInt16(pvPtr) != 31) return "";
                        IntPtr stringPtr = Marshal.ReadIntPtr(pvPtr, 8);
                        if (stringPtr == IntPtr.Zero) return "";
                        return Marshal.PtrToStringUni(stringPtr) ?? "";
                    } finally { PropVariantClear(pvPtr); Marshal.FreeCoTaskMem(pvPtr); Marshal.FreeCoTaskMem(pkPtr); }
                } finally { Release(pps); }
            } finally { Release(psl, vtLink); }
        });
    }
    public static bool SetAumid(string lnkPath, string aumid) {
        return RunOnSTA<bool>(delegate() {
            string savedPath = System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".lnk");
            try {
                IntPtr psl = CreateShellLink();
                if (psl == IntPtr.Zero) return false;
                IntPtr vtLink = Marshal.ReadIntPtr(psl);
                bool saved;
                try { saved = PersistLoadWritable(psl, vtLink, lnkPath) && WriteAumidToStore(psl, vtLink, aumid) && PersistSave(psl, vtLink, savedPath); }
                finally { Release(psl, vtLink); }
                if (saved) WriteInPlace(lnkPath, System.IO.File.ReadAllBytes(savedPath));
                return saved;
            } finally { try { System.IO.File.Delete(savedPath); } catch { } }
        });
    }
    [DllImport("kernel32.dll")] static extern uint GetACP();
    static System.Text.Encoding ansiEncoding;
    static System.Text.Encoding Ansi {
        get {
            if (ansiEncoding == null) {
                try { ansiEncoding = System.Text.Encoding.GetEncoding((int)GetACP()); }
                catch { ansiEncoding = System.Text.Encoding.Default; }
            }
            return ansiEncoding;
        }
    }
    static string ReadAnsiZ(byte[] d, int pos) {
        int end = pos;
        while (end < d.Length && d[end] != 0) end++;
        return Ansi.GetString(d, pos, end - pos);
    }
    static string ReadUniZ(byte[] d, int pos) {
        int end = pos;
        while (end + 1 < d.Length && (d[end] != 0 || d[end + 1] != 0)) end += 2;
        return System.Text.Encoding.Unicode.GetString(d, pos, end - pos);
    }
    static string ReadStoreAumid(byte[] d, int pos, int end) {
        byte[] fmtid = FMTID_AppUserModel.ToByteArray();
        while (pos + 28 <= end) {
            uint storageSize = BitConverter.ToUInt32(d, pos);
            if (storageSize == 0 || pos + storageSize > end) break;
            bool fmtidMatch = true;
            for (int i = 0; i < 16; i++) { if (d[pos + 8 + i] != fmtid[i]) { fmtidMatch = false; break; } }
            if (fmtidMatch) {
                int vpos = pos + 24;
                int vend = pos + (int)storageSize;
                while (vpos + 13 <= vend) {
                    uint valueSize = BitConverter.ToUInt32(d, vpos);
                    if (valueSize == 0 || vpos + valueSize > vend) break;
                    uint propId = BitConverter.ToUInt32(d, vpos + 4);
                    ushort vt   = BitConverter.ToUInt16(d, vpos + 9);
                    if (propId == 5 && vt == 0x1F && vpos + 17 <= vend) return ReadUniZ(d, vpos + 17);
                    vpos += (int)valueSize;
                }
            }
            pos += (int)storageSize;
        }
        return "";
    }
    static void ParseLnk(byte[] d, LnkEntry entry) {
        string target = "", aumid = "", iconPath = "";
        if (d.Length < 0x4C || BitConverter.ToInt32(d, 0) != 0x4C) return;
        uint flags = BitConverter.ToUInt32(d, 20);
        int pos = 0x4C, idListSize = 0;
        if ((flags & 0x01) != 0) {
            if (pos + 2 > d.Length) return;
            idListSize = BitConverter.ToUInt16(d, pos);
            if (idListSize >= 22 && pos + 2 + idListSize <= d.Length && d[pos + 4] == 0x1F) {
                byte[] rootGuid = new byte[16];
                Array.Copy(d, pos + 6, rootGuid, 0, 16);
                entry.IsApplicationLink = new Guid(rootGuid) == CLSID_AppsFolder;
            }
            pos += 2 + idListSize;
            if (pos > d.Length) return;
        }
        if ((flags & 0x02) != 0 && pos + 36 <= d.Length) {
            int li = pos;
            uint liSize  = BitConverter.ToUInt32(d, li);
            uint liHead  = BitConverter.ToUInt32(d, li + 4);
            uint liFlags = BitConverter.ToUInt32(d, li + 8);
            if ((liFlags & 0x01) != 0) {
                if (liHead >= 0x24) {
                    target = ReadUniZ(d, li + (int)BitConverter.ToUInt32(d, li + 28))
                           + ReadUniZ(d, li + (int)BitConverter.ToUInt32(d, li + 32));
                } else {
                    target = ReadAnsiZ(d, li + (int)BitConverter.ToUInt32(d, li + 16))
                           + ReadAnsiZ(d, li + (int)BitConverter.ToUInt32(d, li + 24));
                }
            }
            pos = li + (int)liSize;
            if (pos > d.Length) return;
        }
        bool isUnicode = (flags & 0x80) != 0;
        string relativePath = "";
        uint[] stringDataFlags = new uint[] { 0x04, 0x08, 0x10, 0x20, 0x40 };
        for (int i = 0; i < stringDataFlags.Length; i++) {
            if ((flags & stringDataFlags[i]) == 0) continue;
            if (pos + 2 > d.Length) return;
            int charCount = BitConverter.ToUInt16(d, pos);
            int byteCount = charCount * (isUnicode ? 2 : 1);
            if (pos + 2 + byteCount > d.Length) return;
            string text = (isUnicode ? System.Text.Encoding.Unicode : Ansi).GetString(d, pos + 2, byteCount);
            if (stringDataFlags[i] == 0x08) relativePath = text;
            else if (stringDataFlags[i] == 0x20) entry.Arguments = text.Trim();
            else if (stringDataFlags[i] == 0x40) iconPath = text;
            pos += 2 + byteCount;
        }
        while (pos + 8 <= d.Length) {
            uint blockSize = BitConverter.ToUInt32(d, pos);
            if (blockSize < 8 || pos + blockSize > d.Length) break;
            uint blockSig = BitConverter.ToUInt32(d, pos + 4);
            if (blockSig == 0xA0000001 && blockSize >= 8 + 260 + 520) {
                string envTarget = ReadUniZ(d, pos + 8 + 260);
                if (envTarget.Length == 0) envTarget = ReadAnsiZ(d, pos + 8);
                envTarget = Environment.ExpandEnvironmentVariables(envTarget);
                if (target.Length == 0 || (!System.IO.File.Exists(target) && System.IO.File.Exists(envTarget))) target = envTarget;
            }
            if (blockSig == 0xA0000009 && aumid.Length == 0) {
                aumid = ReadStoreAumid(d, pos + 8, pos + (int)blockSize);
            }
            if (blockSig == 0xA0000007 && iconPath.Length == 0 && blockSize >= 8 + 260 + 520) {
                string envIconPath = ReadUniZ(d, pos + 8 + 260);
                if (envIconPath.Length == 0) envIconPath = ReadAnsiZ(d, pos + 8);
                if (envIconPath.Length > 0) iconPath = envIconPath;
            }
            pos += (int)blockSize;
        }
        if (iconPath.Length > 0) iconPath = Environment.ExpandEnvironmentVariables(iconPath);
        if (target.Length == 0 && idListSize > 0 && !entry.IsApplicationLink) target = PathFromIdList(d, 0x4E, idListSize);
        if (target.Length == 0 && relativePath.Length > 0) {
            try { target = System.IO.Path.GetFullPath(System.IO.Path.Combine(System.IO.Path.GetDirectoryName(entry.LnkPath), relativePath)); } catch { }
        }
        entry.TargetPath = target; entry.Aumid = aumid; entry.IconPath = iconPath;
        if (entry.IsApplicationLink && aumid.Length > 0) { byte[] item = new byte[idListSize]; Array.Copy(d, 0x4E, item, 0, idListSize); ApplicationItems[aumid] = item; }
        entry.IsDamaged = target.Length == 0 && idListSize < 4;
    }
    static string PathFromIdList(byte[] data, int start, int size) {
        int pos = start, end = start + size;
        if (end > data.Length) return "";
        while (pos + 2 <= end && BitConverter.ToUInt16(data, pos) != 0) {
            int itemSize = BitConverter.ToUInt16(data, pos);
            if (itemSize < 4 || pos + itemSize > end) return "";
            pos += itemSize;
        }
        if (pos == start || pos + 2 > end) return "";
        IntPtr pidl = Marshal.AllocCoTaskMem(pos + 2 - start);
        try {
            Marshal.Copy(data, start, pidl, pos + 2 - start);
            System.Text.StringBuilder path = new System.Text.StringBuilder(1024);
            return SHGetPathFromIDListW(pidl, path) ? path.ToString() : "";
        } finally { Marshal.FreeCoTaskMem(pidl); }
    }
    public static int GetIconResourceCount(string filePath) {
        if (!System.IO.File.Exists(filePath)) return 0;
        uint iconResourceCount = ExtractIconExW(filePath, -1, IntPtr.Zero, IntPtr.Zero, 0);
        if (iconResourceCount == 0xFFFFFFFF) return 0;
        return (int)iconResourceCount;
    }
    static void AddLnkFiles(string directory, List<string> lnkPaths) {
        string[] matchedFiles;
        try { matchedFiles = System.IO.Directory.GetFiles(directory, "*.lnk"); } catch { return; }
        for (int i = 0; i < matchedFiles.Length; i++) {
            if (matchedFiles[i].EndsWith(".lnk", StringComparison.OrdinalIgnoreCase)) lnkPaths.Add(matchedFiles[i]);
        }
    }
    static void CollectLnkFiles(string directory, List<string> lnkPaths) {
        AddLnkFiles(directory, lnkPaths);
        string[] subDirectories;
        try { subDirectories = System.IO.Directory.GetDirectories(directory); } catch { return; }
        for (int i = 0; i < subDirectories.Length; i++) {
            if (subDirectories[i].EndsWith("\\Programs\\Startup", StringComparison.OrdinalIgnoreCase)) continue;
            try { if ((System.IO.File.GetAttributes(subDirectories[i]) & System.IO.FileAttributes.ReparsePoint) != 0) continue; }
            catch { continue; }
            CollectLnkFiles(subDirectories[i], lnkPaths);
        }
    }
    public static LnkEntry[] GetLnkCatalog(string directory, bool recurse, int rank) { return ReadLnkFiles(directory, recurse, rank, null); }
    public static LnkEntry[] FindLnkFiles(string directory, bool recurse, int rank, string name) { return ReadLnkFiles(directory, recurse, rank, name); }
    static LnkEntry[] ReadLnkFiles(string directory, bool recurse, int rank, string name) {
        return RunOnSTA<LnkEntry[]>(delegate() {
            List<string> files = new List<string>();
            List<LnkEntry> entries = new List<LnkEntry>();
            if (recurse) CollectLnkFiles(directory, files);
            else AddLnkFiles(directory, files);
            foreach (string file in files) {
                if (name != null && !string.Equals(ToSearchName(System.IO.Path.GetFileNameWithoutExtension(file)), name, StringComparison.OrdinalIgnoreCase)) continue;
                LnkEntry entry = ReadLnk(file);
                entry.Rank = rank;
                entries.Add(entry);
            }
            return entries.ToArray();
        });
    }
    public static LnkEntry ReadShortcut(string lnkPath) { return RunOnSTA<LnkEntry>(delegate() { return ReadLnk(lnkPath); }); }
    static LnkEntry ReadLnk(string lnkPath) {
        LnkEntry entry = new LnkEntry();
        entry.LnkPath     = lnkPath;
        entry.DisplayName = System.IO.Path.GetFileNameWithoutExtension(lnkPath);
        entry.SearchName  = ToSearchName(entry.DisplayName);
        entry.TargetPath  = entry.Arguments = entry.Aumid = entry.IconPath = "";
        try {
            byte[] content = System.IO.File.ReadAllBytes(lnkPath);
            entry.IsDamaged = true;
            ParseLnk(content, entry);
        } catch { }
        return entry;
    }
}
public class LnkEntry {
    public string LnkPath;
    public string DisplayName;
    public string SearchName;
    public string TargetPath;
    public string Arguments;
    public string Aumid;
    public string IconPath;
    public bool IsApplicationLink;
    public bool IsDamaged;
    public int Rank;
}
public class AppEntry {
    public string Aumid;
    public string DisplayName;
    public string SearchName;
    public string TargetParsingPath;
}
public class TaskbandPinList {
    readonly List<byte[]> entries = new List<byte[]>();
    readonly List<byte[]> records = new List<byte[]>();
    bool wasDamaged;
    public bool WasDamaged { get { return wasDamaged; } }
    public static TaskbandPinList Parse(byte[] favorites, byte[] resolve) {
        TaskbandPinList pinList = new TaskbandPinList();
        int pos = 0, last = favorites == null ? -1 : favorites.Length - 1;
        while (pos < last || (pos == last && favorites[pos] != 0xFF)) {
            int end = EntryEnd(favorites, pos, pinList.wasDamaged);
            if (end < 0) { pinList.wasDamaged = true; pos++; continue; }
            byte[] entry = new byte[end - pos];
            Array.Copy(favorites, pos, entry, 0, entry.Length);
            pinList.entries.Add(entry);
            pos = end;
        }
        if (last >= 0 && pos != last) pinList.wasDamaged = true;
        pos = 0;
        while (!pinList.wasDamaged && resolve != null && pos + 4 <= resolve.Length && pinList.records.Count < pinList.entries.Count) {
            uint recordSize = BitConverter.ToUInt32(resolve, pos);
            if (recordSize > (long)resolve.Length - pos - 4) { pinList.records.Clear(); break; }
            byte[] record = new byte[4 + recordSize];
            Array.Copy(resolve, pos, record, 0, record.Length);
            pinList.records.Add(record);
            pos += record.Length;
        }
        while (pinList.records.Count < pinList.entries.Count) pinList.records.Add(new byte[4]);
        return pinList;
    }
    static int EntryEnd(byte[] favorites, int pos, bool rootOnly) {
        if (pos + 7 > favorites.Length) return -1;
        uint pidlSize = BitConverter.ToUInt32(favorites, pos + 1);
        if (pidlSize < 2 || pidlSize > (long)favorites.Length - pos - 5) return -1;
        int end = pos + 5 + (int)pidlSize, item = pos + 5;
        if (rootOnly && (pidlSize < 22 || favorites[pos] != 0 || BitConverter.ToUInt16(favorites, item) < 20 || favorites[item + 2] != 0x1F)) return -1;
        while (item + 2 <= end && BitConverter.ToUInt16(favorites, item) != 0) {
            int itemSize = BitConverter.ToUInt16(favorites, item);
            if (itemSize < 2 || itemSize > end - item) return -1;
            item += itemSize;
        }
        return item + 2 == end ? end : -1;
    }
    public int Count { get { return entries.Count; } }
    public int ActiveCount { get { int count = 0; foreach (byte[] entry in entries) { if (!TaskbarPin.IsRetiredEntry(entry)) count++; } return count; } }
    public byte[] GetEntry(int index) { return entries[index]; }
    public void SetEntry(int index, byte[] entry, bool resetRecord) { entries[index] = entry; if (resetRecord) records[index] = new byte[4]; }
    public void SetRecord(int index, byte[] record) { records[index] = record; }
    public int Add(byte[] entry) { entries.Add(entry); records.Add(new byte[4]); return entries.Count - 1; }
    public void RemoveAt(int index) { entries.RemoveAt(index); records.RemoveAt(index); }
    public bool NeedsRecord(int index, bool replaceForeign) {
        if (TaskbarPin.IsRetiredEntry(entries[index])) return false;
        return records[index].Length == 4 || (replaceForeign && !TaskbarPin.IsWindowsRecord(records[index]));
    }
    public int IndexOfPath(string lnkPath, bool matchFileName) {
        string fileName = System.IO.Path.GetFileName(lnkPath);
        int bestIndex = -1, bestRank = 4;
        for (int i = 0; i < entries.Count; i++) {
            string entryPath = TaskbarPin.GetEntryPath(entries[i]);
            int rank;
            if (string.Equals(entryPath, lnkPath, StringComparison.OrdinalIgnoreCase)) rank = 0;
            else if (matchFileName && entryPath.Length > 0 && string.Equals(System.IO.Path.GetFileName(entryPath), fileName, StringComparison.OrdinalIgnoreCase)) rank = 1;
            else continue;
            if (TaskbarPin.IsRetiredEntry(entries[i])) rank += 2;
            if (rank < bestRank) { bestIndex = i; bestRank = rank; }
        }
        return bestIndex;
    }
    public int IndexOfAppId(string appId) {
        if (string.IsNullOrEmpty(appId)) return -1;
        int retiredIndex = -1;
        for (int i = 0; i < entries.Count; i++) {
            if (!string.Equals(TaskbarPin.GetEntryAppId(entries[i]), appId, StringComparison.OrdinalIgnoreCase)) continue;
            if (!TaskbarPin.IsRetiredEntry(entries[i])) return i;
            if (retiredIndex < 0) retiredIndex = i;
        }
        return retiredIndex;
    }
    public byte[] Favorites { get { return Join(entries, true); } }
    public byte[] Resolve { get { return Join(records, false); } }
    static byte[] Join(List<byte[]> parts, bool terminate) {
        System.IO.MemoryStream ms = new System.IO.MemoryStream();
        foreach (byte[] part in parts) ms.Write(part, 0, part.Length);
        if (terminate) ms.WriteByte(0xFF);
        return ms.ToArray();
    }
}
'@)
    }
    function Open-EffectiveTaskbandKey {
        param([bool]$Writable = $false)
        if ($IsRunningCrossUser) { return [Microsoft.Win32.Registry]::Users.OpenSubKey("$EffectivePrimaryUserSID\$TaskBandRegistrySubKey", $Writable) }
        return [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($TaskBandRegistrySubKey, $Writable)
    }
    #region RESOLUTION HELPERS
    function ConvertTo-ShortcutName {
        param([string]$DisplayName)
        $ShortcutName = ($DisplayName -replace '[\x00-\x1F<>:"/\\|?*]', '_').Trim()
        if ($ShortcutName.Length -gt 100) { $ShortcutName = $ShortcutName.Substring(0, 100).Trim() }
        return $ShortcutName
    }
    function Test-PackagedApplicationId {
        param([string]$ApplicationId)
        return $ApplicationId.IndexOf('!') -ge 0 -and $ApplicationId.IndexOf('\') -lt 0
    }
    function Test-WindowsPath {
        param([string]$FilePath)
        return $FilePath.StartsWith("$env:SystemRoot\", [StringComparison]::OrdinalIgnoreCase)
    }
    function Test-ProgramPath {
        param([string]$FilePath)
        return $FilePath -match '\.(exe|com)$'
    }
    function Test-ProgramShortcut {
        param([string]$ShortcutPath)
        return [TaskbarPin]::GetShortcutTarget($ShortcutPath)[0] -match '\.(exe|com|msc)$'
    }
    function Resolve-CplControlPanelItem {
        param([string]$CplFilePath)
        $CplFileName = [IO.Path]::GetFileName($CplFilePath)
        $CplBaseName = [IO.Path]::GetFileNameWithoutExtension($CplFilePath)
        $CplShellApplication   = New-Object -ComObject Shell.Application
        $ControlPanelNamespace = $CplShellApplication.Namespace('shell:ControlPanelFolder')
        $MatchedResult    = $null
        $NamedAlikeResult = $null
        foreach ($ControlPanelItem in $ControlPanelNamespace.Items()) {
            $ControlPanelItemPath = $ControlPanelItem.Path
            foreach ($GuidMatch in [regex]::Matches($ControlPanelItemPath, '\{[0-9A-Fa-f\-]+\}')) {
                $ModuleFileName = (Get-RegistryText ([Microsoft.Win32.Registry]::ClassesRoot) "CLSID\$($GuidMatch.Value)\InprocServer32" '') -replace '^.*[\\/]', ''
                $IconFileName   = (Get-RegistryText ([Microsoft.Win32.Registry]::ClassesRoot) "CLSID\$($GuidMatch.Value)\DefaultIcon" '') -replace '^.*[\\/]', '' -replace '"?\s*,\s*-?\d+\s*$', ''
                if ($ModuleFileName -eq $CplFileName -or $IconFileName -eq $CplFileName) { $MatchedResult = @{ Name = $ControlPanelItem.Name; Path = $ControlPanelItemPath }; break }
                if (-not $NamedAlikeResult -and $IconFileName.StartsWith($CplBaseName, [StringComparison]::OrdinalIgnoreCase)) { $NamedAlikeResult = @{ Name = $ControlPanelItem.Name; Path = $ControlPanelItemPath } }
            }
            [void][Runtime.InteropServices.Marshal]::ReleaseComObject($ControlPanelItem)
            if ($MatchedResult) { break }
        }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($ControlPanelNamespace)
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($CplShellApplication)
        if ($MatchedResult) { return $MatchedResult }
        return $NamedAlikeResult
    }
    function Get-MatchingFiles {
        param([string]$DirectoryPath, [string]$FileNamePattern)
        if ($FileNamePattern -eq '*.*') { $FileNamePattern = '*' }
        $ExactPattern = $FileNamePattern -replace '([\[\]`])', '`$1'
        return @([IO.Directory]::GetFiles($DirectoryPath, $FileNamePattern) | Where-Object { [IO.Path]::GetFileName($_) -like $ExactPattern })
    }
    function Get-ExecutionAliasDirectories {
        $LocalAppDataDirectories = @($PrimaryLocalAppDataDirectory)
        if ($AllUsers) { $LocalAppDataDirectories += @(Get-UserProfiles | ForEach-Object { $_.LocalAppData }) }
        foreach ($LocalAppDataDirectory in $LocalAppDataDirectories) { if ($LocalAppDataDirectory) { [IO.Path]::Combine($LocalAppDataDirectory, $ExecutionAliasRelativePath) } }
    }
    $ProgramFileExtensions = @('.com', '.exe', '.msc', '.lnk')
    function Resolve-FilesystemInput {
        param([string]$InputPath, [string[]]$FileExtensions = $ProgramFileExtensions)
        if ($InputPath -match '^[A-Za-z]:$') { $InputPath += '\' }
        if ($InputPath -match '^~([\\/]|$)') { $InputPath = $env:USERPROFILE + $InputPath.Substring(1) }
        $InputContainsWildcard = $InputPath -match '[*?]'
        $InputIsPath           = $InputPath -match '[/\\]' -or $InputPath -match '^\.{1,2}$'
        foreach ($BaseDirectory in $RelativeInputDirectories) {
            try {
                $AbsolutePath = [IO.Path]::Combine($BaseDirectory, $InputPath)
                if (-not $InputContainsWildcard) {
                    $AbsolutePath = [IO.Path]::GetFullPath($AbsolutePath)
                    if ([IO.File]::Exists($AbsolutePath) -and ($InputIsPath -or [IO.Path]::HasExtension($InputPath))) { return $AbsolutePath }
                    if ([IO.Directory]::Exists($AbsolutePath) -and $InputIsPath) { return $AbsolutePath }
                } else {
                    $FoundFiles = @(Get-MatchingFiles ([IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($AbsolutePath))) ([IO.Path]::GetFileName($AbsolutePath)))
                    if ($FoundFiles.Count -gt 0) { return $FoundFiles }
                }
            } catch { }
        }
        if ($InputIsPath -or $InputContainsWildcard) { return }
        if ($InputPath.Contains('.')) { $FileExtensions = @('') + $FileExtensions }
        foreach ($SearchDirectory in (@($RelativeInputDirectories) + @($env:PATH -split ';') + @(Get-ExecutionAliasDirectories))) {
            try {
                $SearchDirectory = $SearchDirectory.Trim([char[]]' "')
                if (-not $SearchDirectory -or -not [IO.Directory]::Exists($SearchDirectory)) { continue }
                foreach ($FileExtension in $FileExtensions) {
                    $CandidatePath = [IO.Path]::Combine($SearchDirectory, "$InputPath$FileExtension")
                    if ([IO.File]::Exists($CandidatePath)) { return $CandidatePath }
                }
            } catch { }
        }
        return
    }
    $UninstallerFileName = '^(unins\w*|msiexec)\.exe$'
    $InstallerFileName   = '^(setup|install(er)?|unins\w*|update(r)?|msiexec)\.exe$'
    function Find-ProgramByName {
        param([string]$ProgramName)
        if (-not $ProgramName.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $ProgramName += '.exe' }
        if ($ProgramName -match $InstallerFileName) { return '' }
        $AppPathSubKey = "Software\Microsoft\Windows\CurrentVersion\App Paths\$ProgramName"
        foreach ($RegisteredPath in (Get-RegistryText ([Microsoft.Win32.Registry]::Users) "$EffectivePrimaryUserSID\$AppPathSubKey" ''), (Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) $AppPathSubKey '')) {
            $ProgramPath = [Environment]::ExpandEnvironmentVariables($RegisteredPath.Trim([char[]]' "'))
            if ($ProgramPath -and [IO.File]::Exists($ProgramPath)) { return $ProgramPath }
        }
        $ShortestPath = ''
        foreach ($ShortcutEntry in (Get-ShortcutCatalog)) {
            $ProgramPath = $ShortcutEntry.TargetPath
            if (-not $ProgramPath.EndsWith("\$ProgramName", [StringComparison]::OrdinalIgnoreCase) -or ($ShortestPath -and $ProgramPath.Length -ge $ShortestPath.Length)) { continue }
            if ([IO.File]::Exists($ProgramPath)) { $ShortestPath = $ProgramPath }
        }
        return $ShortestPath
    }
    $PinsForOtherAccounts       = $AllUsers -or $IsRunningCrossUser
    $script:ApplicationPackages = @{}
    function Get-PackagedApplications {
        param([string]$PackageFamilyName)
        $AppModelSubKey = 'Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel'
        if ($AllUsers) { $PackagesKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Classes\$AppModelSubKey\PackageRepository\Packages"); $FolderValueName = 'Path' }
        else           { $PackagesKey = [Microsoft.Win32.Registry]::Users.OpenSubKey("${EffectivePrimaryUserSID}_Classes\$AppModelSubKey\Repository\Packages"); $FolderValueName = 'PackageRootFolder' }
        if (-not $PackagesKey) { return }
        $LatestPackages = @{}
        try {
            foreach ($PackageFullName in $PackagesKey.GetSubKeyNames()) {
                if ($PackageFullName -notmatch '^([^_]+)_([\d.]+)_[^_]+_(neutral)?_([^_]+)$') { continue }
                $Package = @{ FullName = $PackageFullName; Name = $Matches[1]; Version = [version]$Matches[2]; FamilyName = "$($Matches[1])_$($Matches[4])" }
                if ($PackageFamilyName -and $Package.FamilyName -ne $PackageFamilyName) { continue }
                if ($LatestPackages[$Package.FamilyName] -and $LatestPackages[$Package.FamilyName].Version -ge $Package.Version) { continue }
                $Package.InstallPath  = Get-RegistryText $PackagesKey $PackageFullName $FolderValueName
                $Package.ManifestPath = [IO.Path]::Combine($Package.InstallPath, 'AppxManifest.xml')
                if ([IO.File]::Exists($Package.ManifestPath)) { $LatestPackages[$Package.FamilyName] = $Package }
            }
        } finally { $PackagesKey.Close() }
        foreach ($Package in $LatestPackages.Values) {
            $PackageManifest = New-Object System.Xml.XmlDocument
            try { $PackageManifest.Load($Package.ManifestPath) } catch { continue }
            foreach ($VisualElements in $PackageManifest.SelectNodes("//*[local-name()='VisualElements']")) {
                $ApplicationId   = "$($Package.FamilyName)!$($VisualElements.ParentNode.GetAttribute('Id'))"
                $ApplicationName = $VisualElements.GetAttribute('DisplayName')
                if ($ApplicationName -like 'ms-resource:*') { $ApplicationName = [TaskbarPin]::GetPackageText($Package.InstallPath, $Package.Name, $ApplicationName) }
                if (-not $ApplicationName) { $ApplicationName = $Package.Name -replace '^.*\.', '' }
                $script:ApplicationPackages[$ApplicationId] = @{ FullName = $Package.FullName; InstallPath = $Package.InstallPath; SmallLogo = $VisualElements.GetAttribute('Square44x44Logo') }
                @{ Aumid = $ApplicationId; DisplayName = $ApplicationName; SearchName = [TaskbarPin]::ToSearchName($ApplicationName); TargetParsingPath = ''; IsListed = $VisualElements.GetAttribute('AppListEntry') -ne 'none' }
            }
        }
    }
    $script:AppsFolderSnapshot = $null
    function Get-AppsFolderSnapshot {
        if ($null -ne $script:AppsFolderSnapshot) { return $script:AppsFolderSnapshot }
        Initialize-NativeHelper
        $ApplicationEntries = @()
        try { $ApplicationEntries = @([TaskbarPin]::GetAppsFolderEntries()) } catch { }
        if ($PinsForOtherAccounts) {
            $ListedAumids = @{}
            foreach ($ApplicationEntry in $ApplicationEntries) { $ListedAumids[$ApplicationEntry.Aumid] = $true }
            $OtherApplications = @(Get-PackagedApplications | Where-Object { $_.IsListed -and -not $ListedAumids[$_.Aumid] })
            $ApplicationEntries += $OtherApplications
        }
        $script:AppsFolderSnapshot = $ApplicationEntries
        return $script:AppsFolderSnapshot
    }
    $script:ShortcutCatalog = $null
    function Get-ShortcutCatalog {
        param([string]$ExactName)
        if ($null -ne $script:ShortcutCatalog -and -not $ExactName) { return $script:ShortcutCatalog }
        Initialize-NativeHelper
        $ExactName = [TaskbarPin]::ToSearchName($ExactName)
        $ShortcutSearchRoots = @($StartMenuDirectories | ForEach-Object { @{ Directory = $_; Rank = 1; Recurse = $true } })
        if (-not $TaskbarUsesQuickLaunch) { $ShortcutSearchRoots += @{ Directory = $QuickLaunchDirectory; Rank = 2; Recurse = $false } }
        if ($AllUsers) {
            foreach ($UserProfile in @(Get-UserProfiles)) {
                $ShortcutSearchRoots += @{ Directory = [IO.Path]::Combine($UserProfile.RoamingAppData, $StartMenuRelativeAppDataPath);   Rank = 1; Recurse = $true }
                $ShortcutSearchRoots += @{ Directory = [IO.Path]::Combine($UserProfile.RoamingAppData, $QuickLaunchRelativeAppDataPath); Rank = 2; Recurse = $false }
            }
        }
        $CollectedShortcutEntries = New-Object System.Collections.ArrayList
        foreach ($SearchRoot in $ShortcutSearchRoots) {
            if (-not $SearchRoot.Directory -or -not [IO.Directory]::Exists($SearchRoot.Directory)) { continue }
            if ($ExactName) { $CollectedShortcutEntries.AddRange([TaskbarPin]::FindLnkFiles($SearchRoot.Directory, $SearchRoot.Recurse, $SearchRoot.Rank, $ExactName)) }
            else            { $CollectedShortcutEntries.AddRange([TaskbarPin]::GetLnkCatalog($SearchRoot.Directory, $SearchRoot.Recurse, $SearchRoot.Rank)) }
        }
        if ($ExactName) { return @($CollectedShortcutEntries.ToArray()) }
        $script:ShortcutCatalog = @($CollectedShortcutEntries.ToArray())
        return $script:ShortcutCatalog
    }
    $script:FolderSettings  = @{}
    $script:TranslatedNames = @{}
    function Get-TranslatedName {
        param($Shortcut)
        if ($script:TranslatedNames.ContainsKey($Shortcut.LnkPath)) { return $script:TranslatedNames[$Shortcut.LnkPath] }
        $ShortcutDirectory = [IO.Path]::GetDirectoryName($Shortcut.LnkPath)
        if (-not $script:FolderSettings.ContainsKey($ShortcutDirectory)) {
            $script:FolderSettings[$ShortcutDirectory] = ''
            $FolderSettingsPath = [IO.Path]::Combine($ShortcutDirectory, 'desktop.ini')
            if ([IO.File]::Exists($FolderSettingsPath)) { try { $script:FolderSettings[$ShortcutDirectory] = [IO.File]::ReadAllText($FolderSettingsPath) } catch { } }
        }
        $TranslatedName = ''
        if ($script:FolderSettings[$ShortcutDirectory].IndexOf("$($Shortcut.DisplayName).lnk=", [StringComparison]::OrdinalIgnoreCase) -ge 0) { $TranslatedName = [TaskbarPin]::ToSearchName([TaskbarPin]::GetShellDisplayName($Shortcut.LnkPath)) }
        $script:TranslatedNames[$Shortcut.LnkPath] = $TranslatedName
        return $TranslatedName
    }
    function Test-StartMenuPath {
        param([string]$ShortcutPath)
        foreach ($StartMenuDirectory in $StartMenuDirectories) { if ($ShortcutPath.StartsWith("$StartMenuDirectory\", [StringComparison]::OrdinalIgnoreCase)) { return $true } }
        return $false
    }
    function Test-ProgramSwitches {
        param([string]$ProgramArguments)
        return $ProgramArguments -match '\.exe\b' -or $ProgramArguments -notmatch ':\\|\\\\|\.\w{2,4}("|\s|$)'
    }
    function Find-ProgramShortcut {
        param([string]$ProgramPath)
        Initialize-NativeHelper
        $IsProgram         = Test-ProgramPath $ProgramPath
        $IsWindowsProgram  = Test-WindowsPath $ProgramPath
        $KnownShortcut     = $null
        $KnownShortcutPath = [TaskbarPin]::GetProgramShortcut($ProgramPath)
        if ($KnownShortcutPath -and (Test-StartMenuPath $KnownShortcutPath)) { $KnownShortcut = [TaskbarPin]::ReadShortcut($KnownShortcutPath) }
        if ($KnownShortcut -and (-not $IsProgram -or -not $KnownShortcut.Arguments -or ($KnownShortcut.Aumid -and -not $IsWindowsProgram -and (Test-ProgramSwitches $KnownShortcut.Arguments)))) { return $KnownShortcut }
        $ProgramShortcuts = @(foreach ($ShortcutEntry in (Get-ShortcutCatalog)) { if ($ShortcutEntry.TargetPath -eq $ProgramPath) { $ShortcutEntry } })
        foreach ($CatalogRank in 1, 2) {
            $ShortestShortcut = $null
            foreach ($ShortcutEntry in $ProgramShortcuts) {
                if ($ShortcutEntry.Rank -ne $CatalogRank -or ($IsProgram -and $ShortcutEntry.Arguments)) { continue }
                if (-not $ShortestShortcut -or $ShortcutEntry.LnkPath.Length -lt $ShortestShortcut.LnkPath.Length) { $ShortestShortcut = $ShortcutEntry }
            }
            if ($ShortestShortcut) { return $ShortestShortcut }
        }
        if ($IsWindowsProgram) { return $null }
        $ProgramShortcuts = @(foreach ($ShortcutEntry in $ProgramShortcuts) { if (Test-ProgramSwitches $ShortcutEntry.Arguments) { $ShortcutEntry } })
        foreach ($ShortcutEntry in @($ProgramShortcuts | Sort-Object { $_.LnkPath.Length })) { if ($ShortcutEntry.Aumid) { return $ShortcutEntry } }
        if (@($ProgramShortcuts | ForEach-Object { $_.SearchName } | Select-Object -Unique).Count -eq 1) { return $ProgramShortcuts[0] }
        return $null
    }
    function Get-ShortcutProgramAppId {
        param([string]$ShortcutPath)
        $Shortcut = [TaskbarPin]::ReadShortcut($ShortcutPath)
        if ($Shortcut.Aumid -or $Shortcut.Arguments -or -not $Shortcut.TargetPath.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase) -or -not [IO.File]::Exists($Shortcut.TargetPath)) { return '' }
        $ProgramShortcut = Find-ProgramShortcut $Shortcut.TargetPath
        if (-not $ProgramShortcut -or -not $ProgramShortcut.Arguments) { return '' }
        return $ProgramShortcut.Aumid
    }
    function Find-ApplicationShortcut {
        param([string]$ApplicationId, [string]$TargetPath, [string]$DisplayName)
        Initialize-NativeHelper
        $KnownShortcutPath = [TaskbarPin]::GetApplicationShortcut($ApplicationId)
        if ($KnownShortcutPath -and (Test-StartMenuPath $KnownShortcutPath)) { return $KnownShortcutPath }
        $ApplicationFilePath = [TaskbarPin]::GetAppIdFile($ApplicationId)
        $SearchedNames       = @('')
        if ($DisplayName) { $SearchedNames = $DisplayName, '' }
        foreach ($SearchedName in $SearchedNames) {
            foreach ($ShortcutEntry in @(Get-ShortcutCatalog $SearchedName)) {
                if ($ShortcutEntry.Aumid -eq $ApplicationId) { return $ShortcutEntry.LnkPath }
                if ($ShortcutEntry.Aumid) { continue }
                if ($ApplicationFilePath) { if ($ShortcutEntry.TargetPath -eq $ApplicationFilePath -and -not $ShortcutEntry.Arguments) { return $ShortcutEntry.LnkPath }; continue }
                if (-not $TargetPath -or $ShortcutEntry.TargetPath -ne $TargetPath) { continue }
                if ([string]::Equals([TaskbarPin]::GetShortcutAppId($ShortcutEntry.LnkPath), $ApplicationId, [StringComparison]::OrdinalIgnoreCase)) { return $ShortcutEntry.LnkPath }
            }
        }
        return ''
    }
    function Get-ApplicationById {
        param([string]$ApplicationId)
        $Application = [TaskbarPin]::GetApplication($ApplicationId)
        if ($Application -or -not $PinsForOtherAccounts) { return $Application }
        if (Test-PackagedApplicationId $ApplicationId) { return @(Get-PackagedApplications ($ApplicationId -split '!')[0] | Where-Object { $_.Aumid -eq $ApplicationId })[0] }
        return @(Get-ShortcutCatalog | Where-Object { $_.Aumid -eq $ApplicationId } | ForEach-Object { @{ Aumid = $ApplicationId; DisplayName = [TaskbarPin]::GetShellDisplayName($_.LnkPath) } })[0]
    }
    $ProgramsOpeningAnApplication = @{ 'explorer.exe' = 'Microsoft.Windows.Explorer' }
    if ($WindowsBuildNumber -ge 10240) { $ProgramsOpeningAnApplication['calc.exe'] = 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App' }
    function Get-ProgramApplication {
        param([string]$ProgramPath)
        Initialize-NativeHelper
        $ProgramFileName = [IO.Path]::GetFileName($ProgramPath)
        $ApplicationId   = ''
        if ($ProgramPath -match '\\WindowsApps\\') { $ApplicationId = [TaskbarPin]::GetAliasAumid($ProgramPath) }
        elseif (Test-WindowsPath $ProgramPath) {
            $ApplicationId = [string]$ProgramsOpeningAnApplication[$ProgramFileName]
            $RedirectionSubKey = "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$ProgramFileName"
            for ($FilterIndex = 0; -not $ApplicationId -and (Test-RegistrySubKeyExists ([Microsoft.Win32.Registry]::LocalMachine) "$RedirectionSubKey\$FilterIndex"); $FilterIndex++) {
                if ((Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) "$RedirectionSubKey\$FilterIndex" 'AppExecutionAliasRedirect') -ne '1' -or
                    (Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) "$RedirectionSubKey\$FilterIndex" 'FilterFullPath') -ne $ProgramPath) { continue }
                foreach ($AliasDirectory in @(Get-ExecutionAliasDirectories)) {
                    $ApplicationId = [TaskbarPin]::GetAliasAumid([IO.Path]::Combine($AliasDirectory, $ProgramFileName))
                    if ($ApplicationId) { break }
                }
                break
            }
        }
        if ($ApplicationId) {
            $ProgramApplication = Get-ApplicationById $ApplicationId
            if ($ProgramApplication) { return $ProgramApplication }
        }
        if ($ProgramPath -match '\\WindowsApps\\') {
            foreach ($ApplicationEntry in (Get-AppsFolderSnapshot)) { if ($ApplicationEntry.TargetParsingPath -eq $ProgramPath -and (Test-PackagedApplicationId $ApplicationEntry.Aumid)) { return $ApplicationEntry } }
        }
        return $null
    }
    function Find-ApplicationMatches {
        param([string]$NameOrAumidPattern, [bool]$ProgramIsKnown, [bool]$WholeNameOnly)
        Initialize-NativeHelper
        $NameOrAumidPattern = [TaskbarPin]::ToSearchName($NameOrAumidPattern)
        if ($NameOrAumidPattern -match '[*?]') {
            try { $null = ('' -like $NameOrAumidPattern) } catch { $NameOrAumidPattern = [System.Management.Automation.WildcardPattern]::Escape($NameOrAumidPattern) }
            $MatchedApplications = @()
            $MatchedAumids       = @{}
            $MatchedItems        = @{}
            foreach ($ApplicationEntry in @(Select-InstalledApplications $NameOrAumidPattern)) {
                $MatchedApplications += New-ApplicationCandidate $ApplicationEntry
                $MatchedAumids[$ApplicationEntry.Aumid] = $true
            }
            $ListedPrograms = @{}
            foreach ($ApplicationEntry in (Get-AppsFolderSnapshot)) { if ($ApplicationEntry.TargetParsingPath) { $ListedPrograms[$ApplicationEntry.TargetParsingPath] = $true } }
            foreach ($ShortcutEntry in (Get-ShortcutCatalog)) {
                if ($ListedPrograms[$ShortcutEntry.TargetPath] -or ($ShortcutEntry.SearchName -notlike $NameOrAumidPattern -and -not ($PinsForOtherAccounts -and (Get-TranslatedName $ShortcutEntry) -like $NameOrAumidPattern))) { continue }
                $ItemIdentity = "$($ShortcutEntry.TargetPath) $($ShortcutEntry.Arguments)"
                if (($ShortcutEntry.Aumid -and $MatchedAumids[$ShortcutEntry.Aumid]) -or ($ShortcutEntry.TargetPath -and $MatchedItems[$ItemIdentity])) { continue }
                $MatchedApplications += New-ShortcutCandidate $ShortcutEntry
                if ($ShortcutEntry.Aumid) { $MatchedAumids[$ShortcutEntry.Aumid] = $true }
                $MatchedItems[$ItemIdentity] = $true
            }
            return $MatchedApplications
        }
        $LiteralNamePattern = [System.Management.Automation.WildcardPattern]::Escape($NameOrAumidPattern)
        $CandidateMatches   = @(foreach ($ApplicationEntry in (Get-AppsFolderSnapshot)) { if ([string]::Equals($ApplicationEntry.SearchName, $NameOrAumidPattern, [StringComparison]::OrdinalIgnoreCase)) { New-ApplicationCandidate $ApplicationEntry } })
        if ($CandidateMatches.Count -eq 0) { $CandidateMatches = @(foreach ($ApplicationEntry in (Get-AppsFolderSnapshot)) { if (Test-WindowsApplicationName $ApplicationEntry.Aumid $LiteralNamePattern) { New-ApplicationCandidate $ApplicationEntry } }) }
        if ($CandidateMatches.Count -eq 0) {
            $ShortcutName = [string]$WindowsShortcutNames[$NameOrAumidPattern]
            if (-not $ShortcutName) { $ShortcutName = $NameOrAumidPattern }
            $CandidateMatches = @(foreach ($ShortcutEntry in @(Get-ShortcutCatalog $ShortcutName)) { New-ShortcutCandidate $ShortcutEntry })
        }
        if ($CandidateMatches.Count -eq 0 -and $PinsForOtherAccounts) { $CandidateMatches = @(foreach ($ShortcutEntry in (Get-ShortcutCatalog)) { if ($ShortcutEntry.Rank -eq 1 -and (Get-TranslatedName $ShortcutEntry) -eq $NameOrAumidPattern) { New-ShortcutCandidate $ShortcutEntry } }) }
        if ($CandidateMatches.Count -gt 1) { return (Select-SingleApplicationMatch $CandidateMatches $NameOrAumidPattern) }
        if ($CandidateMatches.Count -eq 1) { return $CandidateMatches[0] }
        if ($WholeNameOnly) { return }
        if (-not $ProgramIsKnown) {
            $NamedProgramPath = Find-ProgramByName $NameOrAumidPattern
            if ($NamedProgramPath) { return @{ Kind = 'Program'; ProgramPath = $NamedProgramPath } }
        }
        return Find-NearApplication $NameOrAumidPattern
    }
    function New-ApplicationCandidate {
        param($ApplicationEntry)
        return @{ Kind = 'Aumid'; Aumid = $ApplicationEntry.Aumid; DisplayName = $ApplicationEntry.DisplayName; CandidateTargetPath = [string]$ApplicationEntry.TargetParsingPath; CandidateIconPath = '' }
    }
    function New-ShortcutCandidate {
        param($ShortcutEntry)
        return @{ Kind = 'Lnk'; LnkPath = $ShortcutEntry.LnkPath; DisplayName = $ShortcutEntry.DisplayName; Aumid = [string]$ShortcutEntry.Aumid; CandidateTargetPath = [string]$ShortcutEntry.TargetPath; CandidateIconPath = [string]$ShortcutEntry.IconPath }
    }
    $WindowsApplicationEnglishNames = @{
        'Alarms & Clock'   = 'Microsoft.WindowsAlarms_*'
        'Clock'            = 'Microsoft.WindowsAlarms_*'
        'Game Bar'         = 'Microsoft.XboxGamingOverlay_*'
        'Groove Music'     = 'Microsoft.ZuneMusic_*'
        'Media Player'     = 'Microsoft.ZuneMusic_*'
        'Movies & TV'      = 'Microsoft.ZuneVideo_*'
        'Phone Link'       = 'Microsoft.YourPhone_*'
        'Settings'         = 'windows.immersivecontrolpanel_*'
        'Snip & Sketch'    = 'Microsoft.ScreenSketch_*'
        'Snipping Tool'    = 'Microsoft.ScreenSketch_*'
        'Tips'             = 'Microsoft.Getstarted_*'
        'Voice Recorder'   = 'Microsoft.WindowsSoundRecorder_*'
        'Windows Security' = 'Microsoft.SecHealthUI_*'
        'Xbox Game Bar'    = 'Microsoft.XboxGamingOverlay_*'
    }
    $WindowsShortcutNames = @{
        'Defragment and Optimize Drives' = 'dfrgui'
        'Live Captions'                  = 'LiveCaptions'
        'Local Security Policy'          = 'Security Configuration Management'
        'Magnifier'                      = 'Magnify'
        'Recovery Drive'                 = 'RecoveryDrive'
        'Remote Desktop'                 = 'Remote Desktop Connection'
        'Voice Access'                   = 'VoiceAccess'
        'Windows Memory Diagnostic'      = 'Memory Diagnostics Tool'
        'Windows Tools'                  = 'Administrative Tools'
    }
    function Test-WindowsApplicationName {
        param([string]$ApplicationId, [string]$NamePattern)
        if ($ApplicationId -notmatch '^((?:Microsoft|windows\.)[^_]*)_[^!]*!(.*)$') { return $false }
        $PackageNames = $Matches[1], $Matches[2]
        if ($WindowsApplicationEnglishNames.ContainsKey($NamePattern)) { return $ApplicationId -like $WindowsApplicationEnglishNames[$NamePattern] }
        $IsWildcard = $NamePattern -match '[*?]'
        if ($IsWildcard) { foreach ($EnglishName in $WindowsApplicationEnglishNames.Keys) { if ($EnglishName -like $NamePattern -and $ApplicationId -like $WindowsApplicationEnglishNames[$EnglishName]) { return $true } } }
        $NamePattern = $NamePattern -replace '\s', ''
        foreach ($PackageName in $PackageNames) {
            $ShortName = $PackageName -replace '^.*\.', ''
            if ($ShortName -eq 'App') { continue }
            if (($ShortName -replace '^(Windows|Microsoft|Bing)(?=.)', '') -like $NamePattern -or (-not $IsWildcard -and ($ShortName -like $NamePattern -or $PackageName -like $NamePattern))) { return $true }
        }
        return $false
    }
    function Select-InstalledApplications {
        param([string]$NamePattern)
        foreach ($ApplicationEntry in (Get-AppsFolderSnapshot)) {
            if ($ApplicationEntry.SearchName -like $NamePattern -or [TaskbarPin]::ToSearchName($ApplicationEntry.Aumid) -like $NamePattern -or (Test-WindowsApplicationName $ApplicationEntry.Aumid $NamePattern)) { $ApplicationEntry }
        }
    }
    $MakerNames  = 'Adobe', 'AMD', 'Apple', 'Autodesk', 'Cisco', 'Citrix', 'Corel', 'Dell', 'Google', 'HP', 'IBM', 'Intel', 'Lenovo', 'Logitech', 'Microsoft', 'Microsoft Windows', 'Mozilla', 'NVIDIA', 'Oracle', 'SAP', 'VMware', 'Windows'
    $EditionWord = '^(v?\d[\d.]*[a-z]?|x64|x86|arm64|bits?|new|nouveau|classic|classique|lts|pro|professional|professionnel|enterprise|entreprise|standard|premium|ultimate|community|home|famille|student|education|edition|free|trial|portable|app|desktop|dc|cc|cs\d|stable|sp\d|r\d)$'
    $PreviewWord = '^(preview|beta|alpha|rc\d*|dev|canary|nightly|insiders?)$'
    function Test-CandidateBearsName {
        param($Candidate, [string]$ApplicationName)
        $SearchedName = $ApplicationName -replace '[^\p{L}\p{N}]', ''
        if (Test-PackagedApplicationId ([string]$Candidate.Aumid)) { return ($Candidate.Aumid -replace '_[^_]*$', '' -replace '^[^.]*\.', '' -replace '[^\p{L}\p{N}]', '').StartsWith($SearchedName, [StringComparison]::OrdinalIgnoreCase) }
        $PathNames = @($Candidate.CandidateTargetPath.Split('\') | ForEach-Object { $_ -replace '[^\p{L}\p{N}]', '' })
        return $PathNames -contains $SearchedName -or $PathNames[-1].StartsWith($SearchedName, [StringComparison]::OrdinalIgnoreCase)
    }
    $script:ClosestNames = @()
    $script:NameIsShared = $false
    function Find-NearApplication {
        param([string]$ApplicationName)
        $NearNameRegex  = "^(.*?)(?:^|(?<=[\s(]))$([regex]::Escape($ApplicationName))(?=$|[\s(\[,:\-])(.*)$"
        $NearCandidates = @()
        $OtherNames     = @()
        foreach ($CandidateRank in 0, 1, 2) {
            if ($CandidateRank -eq 0) { $NamedCandidates = @(foreach ($ApplicationEntry in (Get-AppsFolderSnapshot)) { if ($ApplicationEntry.SearchName -match $NearNameRegex) { New-ApplicationCandidate $ApplicationEntry } }) }
            else                      { $NamedCandidates = @(foreach ($ShortcutEntry in (Get-ShortcutCatalog)) { if ($ShortcutEntry.Rank -eq $CandidateRank -and $ShortcutEntry.SearchName -match $NearNameRegex) { New-ShortcutCandidate $ShortcutEntry } }) }
            foreach ($Candidate in $NamedCandidates) {
                $CandidateName = [TaskbarPin]::ToSearchName($Candidate.DisplayName)
                if ($CandidateName -match '^(un-?install|desinstall|deinstall|desinstalar|disinstalla)' -or [IO.Path]::GetFileName($Candidate.CandidateTargetPath) -match $UninstallerFileName) { continue }
                if (-not (Test-PackagedApplicationId ([string]$Candidate.Aumid)) -and $Candidate.CandidateTargetPath -notmatch '\.(exe|msc)$') { continue }
                $null = $CandidateName -match $NearNameRegex
                $MakerName, $FollowingText = $Matches[1].Trim(), $Matches[2]
                if ($MakerName -and $MakerNames -notcontains $MakerName) { $OtherNames += $Candidate.DisplayName; continue }
                $FollowingWords       = @([regex]::Split($FollowingText.ToLowerInvariant(), '[^\p{L}\p{N}.+#]+') | Where-Object { $_ })
                $Candidate.IsPreview  = @($FollowingWords | Where-Object { $_ -match $PreviewWord }).Count -gt 0
                $Candidate.OtherWords = @($FollowingWords | Where-Object { $_ -notmatch $EditionWord -and $_ -notmatch $PreviewWord }) -join ' '
                $Candidate.Version    = @([regex]::Matches(($FollowingText -replace '(?i)\b(x64|x86|arm64|(32|64)[\s-]?bits?)\b', ''), '\d+') | ForEach-Object { $_.Value.PadLeft(9, '0') }) -join '.'
                $NearCandidates += $Candidate
            }
            if ($NearCandidates.Count -gt 0) { break }
        }
        $script:ClosestNames = @($OtherNames | Select-Object -Unique)
        if ($NearCandidates.Count -eq 0) { return }
        if (@($NearCandidates | Where-Object { -not $_.OtherWords }).Count -gt 0) { $NearCandidates = @($NearCandidates | Where-Object { -not $_.OtherWords }) }
        else {
            $script:NameIsShared = @($NearCandidates | ForEach-Object { $_.OtherWords } | Select-Object -Unique).Count -gt 1
            if ($script:NameIsShared -or -not (Test-CandidateBearsName $NearCandidates[0] $ApplicationName)) {
                $script:ClosestNames = @(@($NearCandidates | ForEach-Object { $_.DisplayName }) + $script:ClosestNames | Select-Object -Unique)
                return
            }
        }
        if (@($NearCandidates | Where-Object { -not $_.IsPreview }).Count -gt 0) { $NearCandidates = @($NearCandidates | Where-Object { -not $_.IsPreview }) }
        $LatestVersion  = @($NearCandidates | ForEach-Object { $_.Version } | Sort-Object)[-1]
        $NearCandidates = @($NearCandidates | Where-Object { $_.Version -eq $LatestVersion })
        $NearApplication = $NearCandidates[0]
        if ($NearCandidates.Count -gt 1) { $NearApplication = Select-SingleApplicationMatch $NearCandidates $ApplicationName }
        return $NearApplication
    }
    function Select-MinimumMetricCandidates {
        param($ScoredCandidates)
        $SmallestMetricValue = $ScoredCandidates[0].EliminationMetric
        for ($CandidateIndex = 1; $CandidateIndex -lt $ScoredCandidates.Count; $CandidateIndex++) {
            if ($ScoredCandidates[$CandidateIndex].EliminationMetric -lt $SmallestMetricValue) { $SmallestMetricValue = $ScoredCandidates[$CandidateIndex].EliminationMetric }
        }
        $CandidatesAtMinimum = @()
        foreach ($ScoredCandidate in $ScoredCandidates) {
            if ($ScoredCandidate.EliminationMetric -eq $SmallestMetricValue) { $CandidatesAtMinimum += $ScoredCandidate }
        }
        return $CandidatesAtMinimum
    }
    function Test-CandidateOwnsIcon {
        param($Candidate)
        if ($Candidate.IsUwpApplication) { return $true }
        $WindowsDirectoryPrefix = $env:SystemRoot
        if (-not $WindowsDirectoryPrefix.EndsWith('\')) { $WindowsDirectoryPrefix = $WindowsDirectoryPrefix + '\' }
        $CandidateTargetPath = $Candidate.CandidateTargetPath
        if ($CandidateTargetPath -and $CandidateTargetPath.StartsWith($WindowsDirectoryPrefix, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        $IconSourcePath = $Candidate.CandidateIconPath
        if (-not $IconSourcePath) { $IconSourcePath = $CandidateTargetPath }
        if (-not $IconSourcePath) { return $false }
        if ($IconSourcePath.StartsWith('\\')) { return $true }
        if ($IconSourcePath -match '^.{3,}:[^\\/:]+$') { return $true }
        if ($IconSourcePath.StartsWith($WindowsDirectoryPrefix, [StringComparison]::OrdinalIgnoreCase)) { return $false }
        if ($IconSourcePath.EndsWith('.ico', [StringComparison]::OrdinalIgnoreCase)) { return [IO.File]::Exists($IconSourcePath) }
        return ([TaskbarPin]::GetIconResourceCount($IconSourcePath) -gt 0)
    }
    function Select-ExecutableCandidates {
        param($Candidates)
        $ExecutableCandidates = @(foreach ($Candidate in $Candidates) { if ((Test-PackagedApplicationId ([string]$Candidate.Aumid)) -or $Candidate.CandidateTargetPath.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $Candidate } })
        if ($ExecutableCandidates.Count -gt 0) { return $ExecutableCandidates }
        return $Candidates
    }
    function Select-SingleApplicationMatch {
        param($CandidateMatches, [string]$BareNameInput)
        Initialize-NativeHelper
        foreach ($Candidate in $CandidateMatches) { $Candidate.IsUwpApplication = Test-PackagedApplicationId ([string]$Candidate.Aumid) }
        $RemainingCandidates = @(Select-ExecutableCandidates $CandidateMatches)
        if ($RemainingCandidates.Count -gt 1) {
            $OwnIconCandidates = @()
            foreach ($Candidate in $RemainingCandidates) {
                if (Test-CandidateOwnsIcon $Candidate) { $OwnIconCandidates += $Candidate }
            }
            if ($OwnIconCandidates.Count -gt 0 -and $OwnIconCandidates.Count -lt $RemainingCandidates.Count) {
                $RemainingCandidates = $OwnIconCandidates
            }
        }
        if ($RemainingCandidates.Count -gt 1) {
            foreach ($Candidate in $RemainingCandidates) { $Candidate.EliminationMetric = $Candidate.DisplayName.Length }
            $RemainingCandidates = @(Select-MinimumMetricCandidates $RemainingCandidates)
        }
        if ($RemainingCandidates.Count -gt 1) {
            $MeasurableCandidates   = @()
            $UnmeasurableCandidates = @()
            foreach ($Candidate in $RemainingCandidates) {
                if ($Candidate.CandidateTargetPath) { $MeasurableCandidates += $Candidate } else { $UnmeasurableCandidates += $Candidate }
            }
            if ($UnmeasurableCandidates.Count -eq 0) {
                foreach ($Candidate in $RemainingCandidates) { $Candidate.EliminationMetric = $Candidate.CandidateTargetPath.Split('\').Length }
                $RemainingCandidates = @(Select-MinimumMetricCandidates $RemainingCandidates)
            } elseif ($UnmeasurableCandidates.Count -eq 1 -and $MeasurableCandidates.Count -gt 0) {
                $RemainingCandidates = $UnmeasurableCandidates
            }
        }
        $SelectedApplicationMatch = $RemainingCandidates[0]
        for ($CandidateIndex = 1; $CandidateIndex -lt $RemainingCandidates.Count; $CandidateIndex++) {
            if ([string]::CompareOrdinal($RemainingCandidates[$CandidateIndex].DisplayName, $SelectedApplicationMatch.DisplayName) -lt 0) { $SelectedApplicationMatch = $RemainingCandidates[$CandidateIndex] }
        }
        return $SelectedApplicationMatch
    }
    function New-ApplicationTarget {
        param([string]$ApplicationId, [string]$DisplayName, [string]$TargetPath, [string]$ReplacedProgramPath)
        if (-not (Test-PackagedApplicationId $ApplicationId)) {
            $ApplicationFilePath = Find-ApplicationShortcut $ApplicationId $TargetPath $DisplayName
            if (-not $ApplicationFilePath) { $ApplicationFilePath = [TaskbarPin]::GetAppIdFile($ApplicationId) }
            if ([IO.File]::Exists($ApplicationFilePath) -or [IO.Directory]::Exists($ApplicationFilePath)) { return @{ ResolvedPath = $ApplicationFilePath; DisplayName = $DisplayName; ReplacedProgramPath = $ReplacedProgramPath; ApplicationId = $ApplicationId } }
        }
        return @{ Aumid = $ApplicationId; DisplayName = $DisplayName; ReplacedProgramPath = $ReplacedProgramPath; ApplicationId = $ApplicationId }
    }
    function New-ShortcutTarget {
        param([string]$ShortcutPath)
        return @{ ResolvedPath = $ShortcutPath; DisplayName = [TaskbarPin]::GetShellDisplayName($ShortcutPath) }
    }
    function Get-TargetIdentity {
        param($PinTarget)
        return "$($PinTarget.Aumid)$($PinTarget.ShellItem)$($PinTarget.ResolvedPath)"
    }
    $ControlPanelItem     = '::{26EE0668-A00A-44D7-9371-BEB064C98683}'
    $ControlPanelNames    = $ControlPanelItem, '::{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}'
    $ControlPanelAppId    = 'Microsoft.Windows.ControlPanel'
    $ProgramsOpeningATool = @{ 'eventvwr.exe' = 'Event Viewer'; 'perfmon.exe' = 'Performance Monitor'; 'resmon.exe' = 'Resource Monitor'; 'write.exe' = 'Wordpad' }
    function New-ReplacedProgramTarget {
        param([string]$ProgramPath)
        $WindowsProgramName = ''
        if (Test-WindowsPath $ProgramPath) { $WindowsProgramName = [IO.Path]::GetFileName($ProgramPath) }
        if ($WindowsProgramName -eq 'control.exe') { return @{ ShellItem = $ControlPanelItem; DisplayName = [TaskbarPin]::GetShellDisplayName($ControlPanelItem); ReplacedProgramPath = $ProgramPath; ApplicationId = $ControlPanelAppId } }
        $ToolShortcutName = [string]$ProgramsOpeningATool[$WindowsProgramName]
        if ($ToolShortcutName) {
            foreach ($ToolShortcut in @(Get-ShortcutCatalog $ToolShortcutName)) {
                if ($ToolShortcut.Rank -ne 1) { continue }
                $ToolTarget = New-ShortcutTarget $ToolShortcut.LnkPath
                $ToolTarget.ReplacedProgramPath = $ProgramPath
                return $ToolTarget
            }
        }
        $ProgramApplication = Get-ProgramApplication $ProgramPath
        if (-not $ProgramApplication) { return $null }
        return (New-ApplicationTarget $ProgramApplication.Aumid $ProgramApplication.DisplayName '' $ProgramPath)
    }
    function New-FileTarget {
        param([string]$ResolvedPath)
        $FileExtension = [IO.Path]::GetExtension($ResolvedPath)
        if ($FileExtension -eq '.lnk' -and [IO.File]::Exists($ResolvedPath)) {
            $ReplacementShortcut = New-ReplacementShortcut $ResolvedPath
            if (-not $ReplacementShortcut) { return @{ ResolvedPath = $ResolvedPath; IsGivenShortcut = $true; ProgramAppId = Get-ShortcutProgramAppId $ResolvedPath } }
            return @{ ResolvedPath = $ReplacementShortcut.ShortcutPath; ReplacedProgramPath = $ReplacementShortcut.ReplacedProgramPath; IsGivenShortcut = $true }
        }
        if ('.exe', '.msc' -notcontains $FileExtension -or -not [IO.File]::Exists($ResolvedPath)) { return @{ ResolvedPath = $ResolvedPath } }
        $ReplacedProgramTarget = $null
        if ($FileExtension -eq '.exe') { $ReplacedProgramTarget = New-ReplacedProgramTarget $ResolvedPath }
        if ($ReplacedProgramTarget) {
            return $ReplacedProgramTarget
        }
        $ProgramShortcut = Find-ProgramShortcut $ResolvedPath
        if (-not $ProgramShortcut) { return @{ ResolvedPath = $ResolvedPath; ProgramPath = $ResolvedPath } }
        if ($FileExtension -eq '.exe' -and $ProgramShortcut.Arguments -and -not ($ProgramShortcut.Aumid -and $ProgramShortcut.Arguments -match '\.exe\b')) { return @{ ResolvedPath = $ResolvedPath; ProgramPath = $ResolvedPath; ProgramAppId = $ProgramShortcut.Aumid } }
        $ProgramTarget = New-ShortcutTarget $ProgramShortcut.LnkPath
        $ProgramTarget.ProgramPath = $ResolvedPath
        return $ProgramTarget
    }
    function New-MatchTarget {
        param($ApplicationMatch)
        if ($ApplicationMatch.Kind -eq 'Aumid') { return (New-ApplicationTarget $ApplicationMatch.Aumid $ApplicationMatch.DisplayName ([string]$ApplicationMatch.CandidateTargetPath) '') }
        if ($ApplicationMatch.Kind -eq 'Lnk') { return (New-ShortcutTarget $ApplicationMatch.LnkPath) }
        return (New-FileTarget $ApplicationMatch.ProgramPath)
    }
    $ShellItemName = '^(::\{|shell:|file:)'
    function New-ShellItemTarget {
        param([string]$ItemName)
        $DisplayName      = [TaskbarPin]::GetShellDisplayName($ItemName)
        $ItemShortcutPath = Get-TemporaryShortcutPath 'ShellItem.lnk'
        if (-not $DisplayName -or -not [TaskbarPin]::CreatePidlShortcut($ItemName, $ItemShortcutPath, $null)) { return }
        $ItemPath = [TaskbarPin]::GetShortcutTarget($ItemShortcutPath)[0]
        if ([IO.File]::Exists($ItemPath) -or [IO.Directory]::Exists($ItemPath)) { return (New-FileTarget $ItemPath) }
        $ItemAppId = [TaskbarPin]::GetShortcutAppId($ItemShortcutPath)
        if (-not $ItemAppId) { $ItemAppId = Get-ShortcutFallbackAppId $ItemShortcutPath }
        return @{ ShellItem = $ItemName; DisplayName = $DisplayName; ApplicationId = $ItemAppId }
    }
    function Test-DoubtfulProgram {
        param($ProgramTarget, [string]$ProgramPath, [string]$TypedName)
        if ($ProgramTarget.Aumid) { return $ProgramPath -match '\\WindowsApps\\' -and @(Get-AppsFolderSnapshot | Where-Object { $_.Aumid -eq $ProgramTarget.Aumid }).Count -eq 0 }
        if (-not $ProgramTarget.ProgramPath -or $ProgramTarget.ProgramPath -ne $ProgramTarget.ResolvedPath -or $ProgramTarget.ProgramAppId) { return $false }
        if ([TaskbarPin]::IsConsoleProgram($ProgramPath)) { return $true }
        return (Test-WindowsPath $ProgramPath) -and @(Get-ShortcutCatalog $TypedName | Where-Object { $_.Rank -eq 1 }).Count -gt 0
    }
    function Resolve-PinInput {
        param([string]$InputItem)
        Initialize-NativeHelper
        $script:ClosestNames = @()
        $script:NameIsShared = $false
        if ($InputItem.StartsWith('shell:AppsFolder\', [StringComparison]::OrdinalIgnoreCase)) {
            $AppsFolderItem = $InputItem.Substring(17)
            if (-not $AppsFolderItem) { return }
            if ($AppsFolderItem -notmatch '[*?]') {
                $Application = Get-ApplicationById $AppsFolderItem
                if ($Application) { return (New-ApplicationTarget $Application.Aumid $Application.DisplayName ([string]$Application.TargetParsingPath) '') }
            }
            $AppsFolderItem = [TaskbarPin]::ToSearchName($AppsFolderItem)
            try { $null = ('' -like $AppsFolderItem) } catch { $AppsFolderItem = [System.Management.Automation.WildcardPattern]::Escape($AppsFolderItem) }
            foreach ($InstalledApplication in @(Select-InstalledApplications $AppsFolderItem)) { New-ApplicationTarget $InstalledApplication.Aumid $InstalledApplication.DisplayName ([string]$InstalledApplication.TargetParsingPath) '' }
            return
        }
        if ($InputItem -match $ShellItemName) { return (New-ShellItemTarget $InputItem) }
        $InputIsWildcard = $InputItem -match '[*?]'
        if ($InputItem -match '[/\\]' -or $InputItem -match '^(~|\.{1,2}|[A-Za-z]:)$' -or ($InputIsWildcard -and $InputItem.Contains('.'))) {
            $ResolvedFilePaths = @(Resolve-FilesystemInput $InputItem)
            foreach ($ResolvedFilePath in $ResolvedFilePaths) { New-FileTarget $ResolvedFilePath }
            if ($ResolvedFilePaths.Count -gt 0 -or $InputItem -match '[/\\]') { return }
        }
        if ($InputIsWildcard) {
            $ApplicationMatches = @(Find-ApplicationMatches $InputItem)
            foreach ($ApplicationMatch in $ApplicationMatches) { New-MatchTarget $ApplicationMatch }
            if ($ApplicationMatches.Count -eq 0) { foreach ($ResolvedFilePath in @(Resolve-FilesystemInput $InputItem)) { New-FileTarget $ResolvedFilePath } }
            return
        }
        $ProgramTarget    = $null
        $ResolvedFilePath = Resolve-FilesystemInput $InputItem
        $FileIsLocal      = $false
        if ($ResolvedFilePath) {
            $ProgramTarget = New-FileTarget $ResolvedFilePath
            if ([IO.Path]::GetFileName($ResolvedFilePath) -eq $InputItem) { return $ProgramTarget }
            $FileIsLocal = $RelativeInputDirectories -contains [IO.Path]::GetDirectoryName($ResolvedFilePath) -and -not (Test-WindowsPath $ResolvedFilePath)
            if (-not $FileIsLocal -and -not (Test-DoubtfulProgram $ProgramTarget $ResolvedFilePath $InputItem)) { return $ProgramTarget }
        }
        $ApplicationMatches = @(Find-ApplicationMatches $InputItem ([bool]$ProgramTarget) $FileIsLocal)
        if ($ApplicationMatches.Count -gt 0) { return (New-MatchTarget $ApplicationMatches[0]) }
        if ($ProgramTarget) { if ($script:NameIsShared) { return } else { return $ProgramTarget } }
        $ResolvedFilePath = Resolve-FilesystemInput $InputItem @($env:PATHEXT -split ';')
        if (-not $ResolvedFilePath) { $ResolvedFilePath = Resolve-FilesystemInput ".\$InputItem" }
        if ($ResolvedFilePath) { return (New-FileTarget $ResolvedFilePath) }
    }
    function Copy-WithUserSettings {
        param([string]$SourceShortcutPath, [string]$UserShortcutPath)
        $ShortcutCopyPath = Get-TemporaryShortcutPath ([IO.Path]::GetFileName($UserShortcutPath))
        Copy-ShortcutFile $SourceShortcutPath $ShortcutCopyPath
        $null = [TaskbarPin]::CopyUserSettings($UserShortcutPath, $ShortcutCopyPath)
        return $ShortcutCopyPath
    }
    function New-ReplacementShortcut {
        param([string]$ShortcutPath)
        $Shortcut            = [TaskbarPin]::ReadShortcut($ShortcutPath)
        $PinTarget           = $null
        $ReplacedProgramPath = ''
        if ($Shortcut.IsApplicationLink) {
            $ApplicationId = $Shortcut.Aumid
            if (-not $ApplicationId) { $ApplicationId = [TaskbarPin]::GetShortcutTarget($ShortcutPath)[0] }
            if (-not $ApplicationId -or (Test-PackagedApplicationId $ApplicationId)) { return $null }
            $PinTarget = New-ApplicationTarget $ApplicationId
        } elseif (-not $Shortcut.Aumid -and $Shortcut.TargetPath -eq [IO.Path]::Combine($env:SystemRoot, 'explorer.exe') -and $Shortcut.Arguments -match '^"?shell:AppsFolder\\([^"]+)"?$') {
            $Application = Get-ApplicationById $Matches[1]
            if ($Application) { $PinTarget = New-ApplicationTarget $Application.Aumid $Application.DisplayName ([string]$Application.TargetParsingPath) }
        } elseif (-not $Shortcut.Arguments -and $Shortcut.TargetPath.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) {
            $PinTarget           = New-ReplacedProgramTarget $Shortcut.TargetPath
            $ReplacedProgramPath = $Shortcut.TargetPath
        } elseif (-not $Shortcut.IconPath -and $Shortcut.TargetPath -match '\.(url|website)$' -and [IO.File]::Exists($Shortcut.TargetPath) -and [TaskbarPin]::GetIconLocation($Shortcut.TargetPath)) {
            $PinTarget = @{ ResolvedPath = $Shortcut.TargetPath }
        }
        if (-not $PinTarget -or ($PinTarget.Aumid -and -not (Test-PackagedApplicationId $PinTarget.Aumid)) -or ($ReplacedProgramPath -and -not $PinTarget.Aumid -and (Test-OwnAppId $Shortcut))) { return $null }
        return @{ ShortcutPath = Copy-WithUserSettings (New-PinSource $PinTarget).ShortcutPath $ShortcutPath; ReplacedProgramPath = $ReplacedProgramPath }
    }
    function Get-DirectoryShortcutName {
        param([string]$DirectoryPath)
        $DirectoryName = [IO.Path]::GetFileName($DirectoryPath.TrimEnd('\', '/'))
        if (-not $DirectoryName) { Initialize-NativeHelper; $DirectoryName = ([TaskbarPin]::GetShellDisplayName($DirectoryPath) -replace '[<>:"/\\|?*]', '').Trim() }
        if (-not $DirectoryName) { $DirectoryName = $DirectoryPath -replace '[<>:"/\\|?*]', '' }
        return $DirectoryName
    }
    function Get-ShortcutFallbackAppId {
        param([string]$ShortcutPath)
        $ItemAppId = ''
        $ShortcutTargetPath, $ShortcutArguments = [TaskbarPin]::GetShortcutTarget($ShortcutPath)
        if ($ShortcutTargetPath -notmatch '^([A-Za-z]:|\\)\\') { $ItemAppId = [TaskbarPin]::GetTargetAppId($ShortcutPath) }
        if ($ItemAppId) { return $ItemAppId }
        if ($ControlPanelNames -contains $ShortcutTargetPath) { return $ControlPanelAppId }
        if ($ShortcutTargetPath -match '^::\{ED228FDF-9EA8-4870-83B1-96B02CFE0D52\}\\(\{[^\\]+\})$') {
            $GameSubKey      = "SOFTWARE\Microsoft\Windows\CurrentVersion\GameUX\Games\$($Matches[1])"
            $GameProgramPath = [IO.Path]::Combine((Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) $GameSubKey 'ConfigApplicationPath'), (Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) $GameSubKey 'AppExePath'))
            $GameShortcutPath = Get-TemporaryShortcutPath 'Game.lnk'
            if ([IO.File]::Exists($GameProgramPath) -and [TaskbarPin]::CreateFileShortcut($GameShortcutPath, $GameProgramPath, '', '', '')) { $ItemAppId = [TaskbarPin]::GetShortcutAppId($GameShortcutPath) }
            if ($ItemAppId) { return $ItemAppId }
        }
        if ($ShortcutTargetPath -and $ShortcutArguments) { return "$ShortcutTargetPath $ShortcutArguments" }
        return $ShortcutTargetPath
    }
    function New-PinSource {
        param($PinTarget)
        Initialize-NativeHelper
        $ResolvedPath  = [string]$PinTarget.ResolvedPath
        $FileExtension = [IO.Path]::GetExtension($ResolvedPath)
        $ShortcutPath  = ''
        $FallbackAppId = $ResolvedPath
        if ($PinTarget.Aumid) {
            $ShortcutPath  = Get-TemporaryShortcutPath "$(ConvertTo-ShortcutName $PinTarget.DisplayName).lnk"
            $FallbackAppId = $PinTarget.Aumid
            if (-not [TaskbarPin]::CreateAppShortcut($PinTarget.Aumid, $ShortcutPath)) {
                $Package = $script:ApplicationPackages[$PinTarget.Aumid]
                if (-not $Package -or -not [TaskbarPin]::CreatePackagedAppShortcut($PinTarget.Aumid, $ShortcutPath, $Package.FullName, $Package.InstallPath, $Package.SmallLogo)) { throw "no shortcut could be created for the application '$($PinTarget.Aumid)'" }
            }
        } elseif ($PinTarget.ShellItem) {
            $ShortcutPath = Get-TemporaryShortcutPath "$(ConvertTo-ShortcutName $PinTarget.DisplayName).lnk"
            if (-not [TaskbarPin]::CreatePidlShortcut($PinTarget.ShellItem, $ShortcutPath, $(if (-not $TaskbarUsesQuickLaunch) { $PinTarget.ApplicationId }))) { throw "no shortcut could be created for '$($PinTarget.DisplayName)'" }
        } elseif ([IO.Directory]::Exists($ResolvedPath)) {
            if ($ResolvedPath.Length -gt [IO.Path]::GetPathRoot($ResolvedPath).Length) { $ResolvedPath = $FallbackAppId = $ResolvedPath.TrimEnd('\', '/') }
            $FolderIconLocation = [TaskbarPin]::GetIconLocation($ResolvedPath)
            if (-not $FolderIconLocation) { $FolderIconLocation = [IO.Path]::Combine($env:SystemRoot, 'System32\shell32.dll') + ',3' }
            $ShortcutPath = Get-TemporaryShortcutPath "$(ConvertTo-ShortcutName (Get-DirectoryShortcutName $ResolvedPath)).lnk"
            if (-not [TaskbarPin]::CreateFileShortcut($ShortcutPath, [IO.Path]::Combine($env:SystemRoot, 'explorer.exe'), "`"$ResolvedPath`"", $ResolvedPath, $FolderIconLocation)) { throw "no shortcut could be created for '$ResolvedPath'" }
        } elseif ($FileExtension -eq '.lnk') {
            if (([TaskbarPin]::ReadShortcut($ResolvedPath)).IsDamaged) { throw 'the shortcut is damaged' }
            $ShortcutPath  = $ResolvedPath
            $FallbackAppId = [TaskbarPin]::GetAumid($ResolvedPath)
            if (-not $FallbackAppId) { $FallbackAppId = Get-ShortcutFallbackAppId $ResolvedPath }
        } elseif ($FileExtension -eq '.cpl') {
            $CplControlPanelMatch = Resolve-CplControlPanelItem $ResolvedPath
            if ($CplControlPanelMatch) {
                $ShortcutPath = Get-TemporaryShortcutPath "$(ConvertTo-ShortcutName $CplControlPanelMatch.Name).lnk"
                if ([TaskbarPin]::CreatePidlShortcut($CplControlPanelMatch.Path, $ShortcutPath, $(if (-not $TaskbarUsesQuickLaunch) { $CplControlPanelMatch.Path }))) { $FallbackAppId = $CplControlPanelMatch.Path } else { $ShortcutPath = '' }
            }
            if (-not $ShortcutPath) {
                $ShortcutPath = Get-TemporaryShortcutPath "$(ConvertTo-ShortcutName ([IO.Path]::GetFileNameWithoutExtension($ResolvedPath))).lnk"
                if (-not [TaskbarPin]::CreateFileShortcut($ShortcutPath, [IO.Path]::Combine($env:SystemRoot, 'System32\rundll32.exe'), "shell32.dll,Control_RunDLL `"$ResolvedPath`"", [IO.Path]::GetDirectoryName($ResolvedPath), "$ResolvedPath,0")) { throw "no shortcut could be created for '$ResolvedPath'" }
            }
        } else {
            $FileDisplayName = ''
            if ($FileExtension -eq '.exe') { try { $FileDisplayName = ConvertTo-ShortcutName ([Diagnostics.FileVersionInfo]::GetVersionInfo($ResolvedPath).FileDescription) } catch { } }
            if (-not $FileDisplayName) { $FileDisplayName = ConvertTo-ShortcutName ([IO.Path]::GetFileNameWithoutExtension($ResolvedPath)) }
            $FileIconLocation = ''
            if ('.url', '.website', '.appref-ms' -contains $FileExtension) { $FileIconLocation = [TaskbarPin]::GetIconLocation($ResolvedPath) }
            $ShortcutPath = Get-TemporaryShortcutPath "$FileDisplayName.lnk"
            if (-not [TaskbarPin]::CreateFileShortcut($ShortcutPath, $ResolvedPath, '', [IO.Path]::GetDirectoryName($ResolvedPath), $FileIconLocation)) { throw "no shortcut could be created for '$ResolvedPath'" }
        }
        $ShortcutName = [IO.Path]::GetFileNameWithoutExtension($ShortcutPath)
        if ($PinTarget.DisplayName) { $ShortcutName = ConvertTo-ShortcutName $PinTarget.DisplayName }
        if ($PinTarget.ApplicationId) { $FallbackAppId = $PinTarget.ApplicationId }
        $WindowsAppId = ''
        if ($PinTarget.ProgramAppId) { $FallbackAppId = $PinTarget.ProgramAppId } else { $WindowsAppId = [TaskbarPin]::GetShortcutAppId($ShortcutPath) }
        $PinSource = @{ ShortcutPath = $ShortcutPath; ShortcutFileName = "$ShortcutName.lnk"; ApplicationId = $FallbackAppId; AppIdFromWindows = $false; Aumid = [string]$PinTarget.Aumid; ProgramPath = [string]$PinTarget.ProgramPath; ProgramAppId = [string]$PinTarget.ProgramAppId; ReplacedProgramPath = [string]$PinTarget.ReplacedProgramPath; IsGivenShortcut = [bool]$PinTarget.IsGivenShortcut }
        if ($WindowsAppId) { $PinSource.ApplicationId = $WindowsAppId; $PinSource.AppIdFromWindows = $script:AppResolverAnswers = $true }
        return $PinSource
    }
    #region PIN STATE HELPERS
    $script:PinListChangesRead = $null
    function Enter-PinList {
        param($RegistryKeyHandle)
        for ($AttemptNumber = 1; $AttemptNumber -le 100; $AttemptNumber++) {
            $script:PinListChangesRead = [int]$RegistryKeyHandle.GetValue('FavoritesChanges', 0, $DoNotExpandRegistryOption)
            $null = [TaskbarPin]::WaitForTaskbarReading()
            if (-not [TaskbarPin]::AcquirePinMutex(15000)) { throw 'The taskbar pin list is busy (TaskbarPinListMutex held for 15 s) : nothing was written.' }
            if ([int]$RegistryKeyHandle.GetValue('FavoritesChanges', 0, $DoNotExpandRegistryOption) -eq $script:PinListChangesRead) { return }
            [TaskbarPin]::ReleasePinMutex()
        }
        throw $PinListKeepsChanging
    }
    $PinListKeepsChanging           = 'The pin list keeps changing while it is being prepared : nothing was written, run the script again.'
    $script:PinListChangedMeanwhile = $false
    function Invoke-PinListAction {
        param([scriptblock]$ActionToPerform, $RegistryKeyHandle, [string]$OwnerTaskBarDirectory, [bool]$TakeMutex)
        $script:PinListChangesRead = $null
        for ($AttemptNumber = 1; ; $AttemptNumber++) {
            $script:PinListChangedMeanwhile = $false
            if ($TakeMutex) { Enter-PinList $RegistryKeyHandle }
            try { return (& $ActionToPerform $RegistryKeyHandle $OwnerTaskBarDirectory) }
            catch { if (-not $script:PinListChangedMeanwhile -or $AttemptNumber -ge 5) { throw } }
            finally { if ($TakeMutex) { [TaskbarPin]::ReleasePinMutex() } }
        }
    }
    function Invoke-WithTaskbandKey {
        param([scriptblock]$ActionToPerform)
        $TaskBandRegistryKey = Open-EffectiveTaskbandKey $true
        if (-not $TaskBandRegistryKey) { throw 'The Taskband registry key cannot be opened for writing.' }
        try { return (Invoke-PinListAction $ActionToPerform $TaskBandRegistryKey $TaskBarPinnedDirectory $true) } finally { $TaskBandRegistryKey.Close() }
    }
    function Remove-ShortcutFile {
        param([string]$ShortcutPath)
        if (-not [IO.File]::Exists($ShortcutPath)) { return }
        [IO.File]::SetAttributes($ShortcutPath, [IO.FileAttributes]::Normal)
        [IO.File]::Delete($ShortcutPath)
    }
    function Copy-ShortcutFile {
        param([string]$SourceShortcutPath, [string]$DestinationShortcutPath)
        [IO.File]::Copy($SourceShortcutPath, $DestinationShortcutPath)
        [IO.File]::SetAttributes($DestinationShortcutPath, [IO.FileAttributes]::Normal)
    }
    function Read-TaskbandPinList {
        param($RegistryKeyHandle, [bool]$IsOwnerSession, [string]$OwnerTaskBarDirectory)
        $FavoritesBlob = $RegistryKeyHandle.GetValue('Favorites', $null, $DoNotExpandRegistryOption)
        $ResolveBlob   = $RegistryKeyHandle.GetValue('FavoritesResolve', $null, $DoNotExpandRegistryOption)
        $ListVersion   = $RegistryKeyHandle.GetValue('FavoritesVersion', $null, $DoNotExpandRegistryOption) -as [int]
        $PinList       = [TaskbandPinList]::Parse($FavoritesBlob, $ResolveBlob)
        $ListedCount   = $PinList.Count
        $ActiveCount   = $PinList.ActiveCount
        $WindowsCount  = -1
        if ($IsOwnerSession) { $WindowsCount = [TaskbarPin]::CountPinnedItems() }
        if ($ListVersion -gt 3 -or $WindowsCount -gt $ListedCount -or (-not $IsOwnerSession -and $PinList.WasDamaged -and $ListedCount -eq 0)) {
            throw 'Windows keeps this pin list in a form this script does not know : nothing was written.'
        }
        if ($PinList.WasDamaged) {
            if ([IO.Directory]::Exists($OwnerTaskBarDirectory)) {
                foreach ($UnlistedShortcut in @([TaskbarPin]::GetLnkCatalog($OwnerTaskBarDirectory, $false, 0) | Sort-Object { [IO.File]::GetCreationTimeUtc($_.LnkPath) })) {
                    if ($PinList.IndexOfPath($UnlistedShortcut.LnkPath, -not $IsOwnerSession) -ge 0) { continue }
                    $UnlistedApplicationId = [TaskbarPin]::GetShortcutAppId($UnlistedShortcut.LnkPath)
                    if (-not $UnlistedApplicationId) { $UnlistedApplicationId = Get-ShortcutFallbackAppId $UnlistedShortcut.LnkPath }
                    $RestoredEntry = $null
                    if ($UnlistedApplicationId) { $RestoredEntry = [TaskbarPin]::GetPinEntry($UnlistedShortcut.LnkPath, $UnlistedApplicationId, $true) }
                    if ($RestoredEntry) { $null = $PinList.Add($RestoredEntry) }
                }
            }
        }
        return @{ FavoritesBlob = $FavoritesBlob; ResolveBlob = $ResolveBlob; PinList = $PinList; ListedCount = $ListedCount; WindowsReadsIt = $WindowsCount -eq $ActiveCount }
    }
    function Save-TaskbandPinList {
        param($RegistryKeyHandle, $PinListState)
        $FavoritesBlob = $PinListState.PinList.Favorites
        $ResolveBlob   = $PinListState.PinList.Resolve
        if ([TaskbarPin]::BytesEqual($FavoritesBlob, $PinListState.FavoritesBlob) -and [TaskbarPin]::BytesEqual($ResolveBlob, $PinListState.ResolveBlob)) { return $false }
        $FavoritesChangesCounter = [int]$RegistryKeyHandle.GetValue('FavoritesChanges', 0, $DoNotExpandRegistryOption)
        $TaskbarMayBeReading     = $null -ne $script:PinListChangesRead -and $FavoritesChangesCounter -ne $script:PinListChangesRead -and $FavoritesBlob.Length -gt @($PinListState.FavoritesBlob).Length
        if ($TaskbarMayBeReading -or
            -not [TaskbarPin]::BytesEqual($RegistryKeyHandle.GetValue('Favorites', $null, $DoNotExpandRegistryOption), $PinListState.FavoritesBlob) -or
            -not [TaskbarPin]::BytesEqual($RegistryKeyHandle.GetValue('FavoritesResolve', $null, $DoNotExpandRegistryOption), $PinListState.ResolveBlob)) {
            $script:PinListChangedMeanwhile = $true
            throw $PinListKeepsChanging
        }
        $NextFavoritesChangesCounter = [BitConverter]::ToInt32([BitConverter]::GetBytes([long]$FavoritesChangesCounter + 1), 0)
        $ValuesToWrite = @(
            @{ Name = 'FavoritesResolve'; Data = $ResolveBlob;                 Kind = $BinaryRegistryValueKind },
            @{ Name = 'Favorites';        Data = $FavoritesBlob;               Kind = $BinaryRegistryValueKind },
            @{ Name = 'FavoritesVersion'; Data = 3;                            Kind = $DwordRegistryValueKind },
            @{ Name = 'FavoritesChanges'; Data = $NextFavoritesChangesCounter; Kind = $DwordRegistryValueKind })
        if ($PinListState.PinList.Count -lt $PinListState.ListedCount) { $ValuesToWrite[0], $ValuesToWrite[1] = $ValuesToWrite[1], $ValuesToWrite[0] }
        $PreviousValues = @()
        try {
            foreach ($ValueToWrite in $ValuesToWrite) {
                $PreviousData = $RegistryKeyHandle.GetValue($ValueToWrite.Name, $null, $DoNotExpandRegistryOption)
                $PreviousValues += @{ Name = $ValueToWrite.Name; Data = $PreviousData; Kind = $(if ($null -ne $PreviousData) { $RegistryKeyHandle.GetValueKind($ValueToWrite.Name) }) }
                $RegistryKeyHandle.SetValue($ValueToWrite.Name, $ValueToWrite.Data, $ValueToWrite.Kind)
            }
            if ($PinListState.WindowsReadsIt) {
                $WindowsCount = [TaskbarPin]::CountPinnedItems()
                if ($WindowsCount -lt $PinListState.PinList.ActiveCount) { throw "Windows reads $WindowsCount pins of the $($PinListState.PinList.ActiveCount) written : the previous list was put back." }
            }
        } catch {
            [array]::Reverse($PreviousValues)
            foreach ($PreviousValue in $PreviousValues) {
                try {
                    if ($null -eq $PreviousValue.Data) { $RegistryKeyHandle.DeleteValue($PreviousValue.Name, $false) }
                    else { $RegistryKeyHandle.SetValue($PreviousValue.Name, $PreviousValue.Data, $PreviousValue.Kind) }
                } catch { }
            }
            throw
        }
        return $true
    }
    function Test-TaskBarShortcutPath {
        param([string]$ShortcutPath)
        return $ShortcutPath.EndsWith('.lnk', [StringComparison]::OrdinalIgnoreCase) -and ([string][IO.Path]::GetDirectoryName($ShortcutPath)).EndsWith('\User Pinned\TaskBar', [StringComparison]::OrdinalIgnoreCase)
    }
    function Get-EntryShortcutPath {
        param([byte[]]$PinnedEntry, [bool]$IsOwnerSession, [string]$OwnerTaskBarDirectory)
        $EntryPath = [TaskbarPin]::GetEntryPath($PinnedEntry)
        if ($IsOwnerSession -or -not $EntryPath -or -not [TaskbarPin]::IsProfileRelativeEntry($PinnedEntry)) { return $EntryPath }
        if (-not (Test-TaskBarShortcutPath $EntryPath)) { return '' }
        return [IO.Path]::Combine($OwnerTaskBarDirectory, [IO.Path]::GetFileName($EntryPath))
    }
    function Set-EntryResolveRecord {
        param($PinList, [int]$EntryIndex, [bool]$ReplaceForeignRecord)
        if (-not $PinList.NeedsRecord($EntryIndex, $ReplaceForeignRecord)) { return $false }
        try {
            $PinList.SetRecord($EntryIndex, [TaskbarPin]::BuildResolveRecord($PinList.GetEntry($EntryIndex)))
            return $true
        } catch {
            return $false
        }
    }
    $script:AppResolverAnswers = $null
    function Test-AppResolver {
        if ($null -ne $script:AppResolverAnswers) { return $script:AppResolverAnswers }
        $script:AppResolverAnswers = $false
        try {
            $ProbeShortcutPath = Get-TemporaryShortcutPath 'AppResolverProbe.lnk'
            if ([TaskbarPin]::CreateFileShortcut($ProbeShortcutPath, [IO.Path]::Combine($env:SystemRoot, 'explorer.exe'), '', '', '') -and [TaskbarPin]::GetShortcutAppId($ProbeShortcutPath)) { $script:AppResolverAnswers = $true }
        } catch { }
        return $script:AppResolverAnswers
    }
    function Test-ShortcutTargetExists {
        param($Shortcut)
        if ($Shortcut.IsDamaged) { return $false }
        if (-not $Shortcut.TargetPath -or $Shortcut.TargetPath.StartsWith('\\') -or [IO.File]::Exists($Shortcut.TargetPath) -or [IO.Directory]::Exists($Shortcut.TargetPath)) { return $true }
        try { return -not [IO.Directory]::Exists([IO.Path]::GetPathRoot($Shortcut.TargetPath)) } catch { return $false }
    }
    function Set-SourceShortcutAppId {
        param($PinSource, [string]$PinnedShortcutPath)
        if ([TaskbarPin]::GetAumid($PinSource.ShortcutPath) -or (-not $PinSource.ProgramAppId -and -not (Test-AppResolver))) { return $PinSource.ShortcutPath }
        if ($PinSource.AppIdFromWindows -and (Test-ProgramShortcut $PinSource.ShortcutPath) -and -not ([IO.File]::Exists($PinnedShortcutPath) -and
            [string]::Equals([TaskbarPin]::GetAumid($PinnedShortcutPath), $PinSource.ApplicationId, [StringComparison]::OrdinalIgnoreCase))) { return $PinSource.ShortcutPath }
        $SourceShortcutCopyPath = Get-TemporaryShortcutPath ([IO.Path]::GetFileName($PinSource.ShortcutPath))
        Copy-ShortcutFile $PinSource.ShortcutPath $SourceShortcutCopyPath
        $null = [TaskbarPin]::SetAumid($SourceShortcutCopyPath, $PinSource.ApplicationId)
        return $SourceShortcutCopyPath
    }
    function Get-AvailablePinnedShortcutPath {
        param([string]$ProposedShortcutPath, [string]$ApplicationId, $PinList, [bool]$IsOwnerSession)
        $ShortcutDirectory     = [IO.Path]::GetDirectoryName($ProposedShortcutPath)
        $ShortcutBaseName      = [IO.Path]::GetFileNameWithoutExtension($ProposedShortcutPath)
        $CandidateShortcutPath = $ProposedShortcutPath
        for ($NameSuffix = 2; [IO.File]::Exists($CandidateShortcutPath); $NameSuffix++) {
            $ExistingApplicationId = [TaskbarPin]::GetShortcutAppId($CandidateShortcutPath)
            if (-not $ExistingApplicationId) { $ExistingApplicationId = Get-ShortcutFallbackAppId $CandidateShortcutPath }
            if ($ExistingApplicationId -and [string]::Equals($ExistingApplicationId, $ApplicationId, [StringComparison]::OrdinalIgnoreCase)) { break }
            $ExistingShortcut = [TaskbarPin]::ReadShortcut($CandidateShortcutPath)
            if ($ExistingShortcut.IsDamaged) {
                $ListedEntryIndex = $PinList.IndexOfPath($CandidateShortcutPath, -not $IsOwnerSession)
                if ($ListedEntryIndex -lt 0) { break }
                $ListedEntry = $PinList.GetEntry($ListedEntryIndex)
                if ([TaskbarPin]::IsRetiredEntry($ListedEntry) -or -not [TaskbarPin]::GetEntryAppId($ListedEntry)) { break }
            } elseif (-not (Test-ShortcutTargetExists $ExistingShortcut)) { break }
            $CandidateShortcutPath = [IO.Path]::Combine($ShortcutDirectory, "$ShortcutBaseName ($NameSuffix).lnk")
        }
        return $CandidateShortcutPath
    }
    function Update-PinnedShortcut {
        param([string]$PinnedShortcutPath, [string]$SourceShortcutPath)
        $PreviousContent   = [IO.File]::ReadAllBytes($PinnedShortcutPath)
        $PreviousWriteTime = [IO.File]::GetLastWriteTimeUtc($PinnedShortcutPath)
        if ($SourceShortcutPath -and -not [string]::Equals($SourceShortcutPath, $PinnedShortcutPath, [StringComparison]::OrdinalIgnoreCase)) {
            $null = [TaskbarPin]::WriteInPlace($PinnedShortcutPath, [IO.File]::ReadAllBytes($SourceShortcutPath))
        }
        $null = [TaskbarPin]::EmbedStreamIcon($PinnedShortcutPath)
        if ([TaskbarPin]::BytesEqual([IO.File]::ReadAllBytes($PinnedShortcutPath), $PreviousContent)) {
            if ([IO.File]::GetLastWriteTimeUtc($PinnedShortcutPath) -ne $PreviousWriteTime) { [IO.File]::SetLastWriteTimeUtc($PinnedShortcutPath, $PreviousWriteTime) }
            return $false
        }
        Set-LaterWriteTime $PinnedShortcutPath $PreviousWriteTime
        return $true
    }
    function Set-LaterWriteTime {
        param([string]$ShortcutPath, [DateTime]$PreviousWriteTime)
        if (([IO.File]::GetLastWriteTimeUtc($ShortcutPath) - $PreviousWriteTime).TotalSeconds -lt 2) { [IO.File]::SetLastWriteTimeUtc($ShortcutPath, $PreviousWriteTime.AddSeconds(2)) }
    }
    function Find-PinnedApplication {
        param($PinList, $PinSource, [bool]$IsOwnerSession, [string]$OwnerTaskBarDirectory)
        $EntryIndex = $PinList.IndexOfAppId($PinSource.ApplicationId)
        if ($EntryIndex -ge 0 -and [TaskbarPin]::IsRetiredEntry($PinList.GetEntry($EntryIndex))) { $EntryIndex = -1 }
        if ($EntryIndex -lt 0 -and ($PinSource.ProgramPath -or $PinSource.ReplacedProgramPath)) {
            foreach ($PinnedShortcut in @([TaskbarPin]::GetLnkCatalog($OwnerTaskBarDirectory, $false, 0))) {
                $PinnedTargetPath = $PinnedShortcut.TargetPath
                if (-not $PinnedTargetPath -or ($PinnedShortcut.Arguments -and (Test-ProgramPath $PinnedTargetPath))) { continue }
                if ($PinnedTargetPath -ne $PinSource.ReplacedProgramPath -and ($PinnedTargetPath -ne $PinSource.ProgramPath -or (Test-OwnAppId $PinnedShortcut))) { continue }
                $EntryIndex = $PinList.IndexOfPath($PinnedShortcut.LnkPath, -not $IsOwnerSession)
                if ($EntryIndex -ge 0 -and [TaskbarPin]::IsRetiredEntry($PinList.GetEntry($EntryIndex))) { $EntryIndex = -1 }
                if ($EntryIndex -ge 0) { break }
            }
        }
        if ($EntryIndex -lt 0) { return $null }
        $PinnedShortcutPath = Get-EntryShortcutPath $PinList.GetEntry($EntryIndex) $IsOwnerSession $OwnerTaskBarDirectory
        if (-not (Test-TaskBarShortcutPath $PinnedShortcutPath)) { $PinnedShortcutPath = '' }
        return @{ EntryIndex = $EntryIndex; ShortcutPath = $PinnedShortcutPath }
    }
    function Test-OwnAppId {
        param($Shortcut)
        return [bool]$Shortcut.Aumid -and [TaskbarPin]::GetAppIdFile($Shortcut.Aumid) -ne $Shortcut.TargetPath
    }
    function Test-PinnedShortcutOutdated {
        param([string]$PinnedShortcutPath, $PinSource)
        if ($PinSource.IsGivenShortcut) { return $true }
        $PinnedShortcut = [TaskbarPin]::ReadShortcut($PinnedShortcutPath)
        if ($PinnedShortcut.IsApplicationLink) { return -not $PinSource.Aumid }
        if ($PinSource.ReplacedProgramPath -and $PinnedShortcut.TargetPath -eq $PinSource.ReplacedProgramPath) { return $true }
        if (-not (Test-ShortcutTargetExists $PinnedShortcut)) { return $true }
        if ($PinSource.ProgramPath -and $PinnedShortcut.TargetPath -eq $PinSource.ProgramPath -and -not (Test-OwnAppId $PinnedShortcut)) {
            $PinnedApplicationId = [TaskbarPin]::GetShortcutAppId($PinnedShortcutPath)
            return $PinnedApplicationId -and $PinnedApplicationId -ne $PinSource.ApplicationId
        }
        return [bool]$PinSource.ProgramPath -and $PinnedShortcut.TargetPath -and $PinnedShortcut.TargetPath -ne $PinSource.ProgramPath -and
               [IO.Path]::GetFileName($PinnedShortcut.TargetPath) -eq [IO.Path]::GetFileName($PinSource.ProgramPath)
    }
    function Add-PinnedItems {
        param($RegistryKeyHandle, $PinSources, [bool]$IsOwnerSession, [bool]$IsPrimaryUser, [string]$OwnerTaskBarDirectory, [bool]$EntriesAreRelative)
        $PinListState     = Read-TaskbandPinList $RegistryKeyHandle $IsOwnerSession $OwnerTaskBarDirectory
        $PinList          = $PinListState.PinList
        $PinResults       = @()
        $CreatedShortcuts = @()
        foreach ($PinSource in $PinSources) {
            $PinResult = @{ ShortcutFileName = $PinSource.ShortcutFileName; ShortcutPath = ''; IsPinned = $false; FailureReason = ''; WasChanged = $false; NeedsReload = $false }
            $PinResults += $PinResult
            $CreatedShortcutPath = ''
            try {
                $ApplicationId     = $PinSource.ApplicationId
                $PinnedApplication = Find-PinnedApplication $PinList $PinSource $IsOwnerSession $OwnerTaskBarDirectory
                if ($PinnedApplication -and -not $PinnedApplication.ShortcutPath) {
                    $PinResult.IsPinned = $true
                    continue
                }
                if ($PinnedApplication) {
                    $EntryIndex         = $PinnedApplication.EntryIndex
                    $PinnedShortcutPath = $PinnedApplication.ShortcutPath
                } else {
                    $PinnedShortcutPath = Get-AvailablePinnedShortcutPath ([IO.Path]::Combine($OwnerTaskBarDirectory, $PinSource.ShortcutFileName)) $ApplicationId $PinList $IsOwnerSession
                    $EntryIndex         = $PinList.IndexOfPath($PinnedShortcutPath, -not $IsOwnerSession)
                    if ($EntryIndex -lt 0) { $EntryIndex = $PinList.IndexOfAppId($ApplicationId) }
                }
                $PinResult.ShortcutPath     = $PinnedShortcutPath
                $PinResult.ShortcutFileName = [IO.Path]::GetFileName($PinnedShortcutPath)
                if ([IO.File]::Exists($PinnedShortcutPath)) {
                    if (Test-PinnedShortcutOutdated $PinnedShortcutPath $PinSource) {
                        $SourceShortcutPath = Set-SourceShortcutAppId $PinSource $PinnedShortcutPath
                        if (-not $PinSource.IsGivenShortcut) { $SourceShortcutPath = Copy-WithUserSettings $SourceShortcutPath $PinnedShortcutPath }
                        $PinResult.NeedsReload = $PinResult.WasChanged = Update-PinnedShortcut $PinnedShortcutPath $SourceShortcutPath
                    }
                } else {
                    $SourceShortcutPath  = Set-SourceShortcutAppId $PinSource $PinnedShortcutPath
                    $CreatedShortcutPath = $PinnedShortcutPath
                    Copy-ShortcutFile $SourceShortcutPath $PinnedShortcutPath
                    $null = [TaskbarPin]::EmbedStreamIcon($PinnedShortcutPath)
                    $PinResult.WasChanged = $true
                }
                if ($IsPrimaryUser) {
                    $PinnedApplicationId = [TaskbarPin]::GetShortcutAppId($PinnedShortcutPath)
                    if ($PinnedApplicationId) { $ApplicationId = $PinnedApplicationId }
                }
                $EntryState = 'already pinned'
                if ($EntryIndex -lt 0 -or [TaskbarPin]::IsRetiredEntry($PinList.GetEntry($EntryIndex))) {
                    $NewEntry = [TaskbarPin]::GetPinEntry($PinnedShortcutPath, $ApplicationId, $EntriesAreRelative)
                    if (-not $NewEntry) { throw 'the shell gives no item for its shortcut' }
                    if ($EntryIndex -lt 0) { $EntryIndex = $PinList.Add($NewEntry); $EntryState = 'entry added' }
                    else { $PinList.SetEntry($EntryIndex, $NewEntry, $true); $EntryState = 'retired entry replaced' }
                } else {
                    $RepairedEntry = [TaskbarPin]::FixEntry($PinList.GetEntry($EntryIndex), $ApplicationId)
                    if ($RepairedEntry) { $PinList.SetEntry($EntryIndex, $RepairedEntry, $false); $EntryState = 'entry repaired' }
                }
                if ($EntryState -ne 'already pinned') {
                    $PinResult.WasChanged = $true
                    if (-not $CreatedShortcutPath) { $PinResult.NeedsReload = $true }
                }
                $null = Set-EntryResolveRecord $PinList $EntryIndex $true
                $PinResult.IsPinned = $true
                if ($CreatedShortcutPath) { $CreatedShortcuts += $CreatedShortcutPath }
            } catch {
                $PinResult.FailureReason = $_.Exception.Message
                if ($CreatedShortcutPath) { try { Remove-ShortcutFile $CreatedShortcutPath } catch { } }
            }
        }
        for ($EntryIndex = 0; $EntryIndex -lt $PinList.Count; $EntryIndex++) {
            $null = Set-EntryResolveRecord $PinList $EntryIndex $false
        }
        try { $null = Save-TaskbandPinList $RegistryKeyHandle $PinListState }
        catch {
            foreach ($CreatedShortcut in $CreatedShortcuts) { try { Remove-ShortcutFile $CreatedShortcut } catch { } }
            throw
        }
        return $PinResults
    }
    #region OTHER PROFILES
    $script:UserProfiles = $null
    function Get-UserProfiles {
        if ($null -ne $script:UserProfiles) { return $script:UserProfiles }
        $DiscoveredProfiles = @()
        $ProfileListRegistryKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($ProfileListRegistrySubKey)
        if ($ProfileListRegistryKey) {
            try {
                foreach ($ProfileSid in $ProfileListRegistryKey.GetSubKeyNames()) {
                    if ($ProfileSid -notmatch $UserAccountSidPattern -or $ProfileSid -eq $EffectivePrimaryUserSID) { continue }
                    $ProfileImagePath = Get-RegistryText $ProfileListRegistryKey $ProfileSid 'ProfileImagePath'
                    if ($ProfileImagePath -and [IO.Directory]::Exists($ProfileImagePath)) { $DiscoveredProfiles += @{ SID = $ProfileSid; ProfilePath = $ProfileImagePath } }
                }
                $DefaultProfilePath = [string]$ProfileListRegistryKey.GetValue('Default', '')
                if ($DefaultProfilePath -and [IO.File]::Exists([IO.Path]::Combine($DefaultProfilePath, 'NTUSER.DAT'))) { $DiscoveredProfiles += @{ SID = 'Default'; ProfilePath = $DefaultProfilePath } }
            } finally { $ProfileListRegistryKey.Close() }
        }
        foreach ($DiscoveredProfile in $DiscoveredProfiles) {
            $DiscoveredProfile.RoamingAppData = [IO.Path]::Combine($DiscoveredProfile.ProfilePath, 'AppData\Roaming')
            $DiscoveredProfile.LocalAppData   = [IO.Path]::Combine($DiscoveredProfile.ProfilePath, 'AppData\Local')
        }
        $script:UserProfiles = $DiscoveredProfiles
        return $DiscoveredProfiles
    }
    function Get-ProfileTaskBarDirectory {
        param([string]$HiveKeyName, $UserProfile)
        $RoamingAppDataDirectory = ''
        $ShellFoldersKey = [Microsoft.Win32.Registry]::Users.OpenSubKey("$HiveKeyName\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
        if ($ShellFoldersKey) { $RoamingAppDataDirectory = [string]$ShellFoldersKey.GetValue('AppData', '', $DoNotExpandRegistryOption); $ShellFoldersKey.Close() }
        if ($RoamingAppDataDirectory -match '%USERNAME%') {
            try { $RoamingAppDataDirectory = $RoamingAppDataDirectory -replace '%USERNAME%', ((New-Object System.Security.Principal.SecurityIdentifier($UserProfile.SID)).Translate([System.Security.Principal.NTAccount]).Value -replace '^.*\\', '').Replace('$', '$$') } catch { }
        }
        $RoamingAppDataDirectory = $RoamingAppDataDirectory -replace '%USERPROFILE%', $UserProfile.ProfilePath.Replace('$', '$$')
        if (-not $RoamingAppDataDirectory -or $RoamingAppDataDirectory.Contains('%')) { $RoamingAppDataDirectory = $UserProfile.RoamingAppData }
        return [IO.Path]::Combine($RoamingAppDataDirectory, $TaskBarRelativeAppDataPath)
    }
    function Assert-ProfileWithoutLinks {
        param([string]$ProfilePath, [string]$ProfileTaskBarDirectory)
        $PathsToCheck  = @()
        $DirectoryPath = $ProfileTaskBarDirectory
        while ($DirectoryPath -and $DirectoryPath.StartsWith("$ProfilePath\", [StringComparison]::OrdinalIgnoreCase)) {
            if ([IO.Directory]::Exists($DirectoryPath)) { $PathsToCheck += $DirectoryPath }
            $DirectoryPath = [IO.Path]::GetDirectoryName($DirectoryPath)
        }
        if ([IO.Directory]::Exists($ProfileTaskBarDirectory)) { $PathsToCheck += [IO.Directory]::GetFiles($ProfileTaskBarDirectory) }
        foreach ($PathToCheck in $PathsToCheck) { if ([IO.File]::GetAttributes($PathToCheck) -band [IO.FileAttributes]::ReparsePoint) { throw "'$PathToCheck' is a link to another place" } }
    }
    function Invoke-WithOfflineHive {
        param($UserProfile, [bool]$CreateKey, [scriptblock]$ActionToPerform)
        $NtUserDatFilePath = [IO.Path]::Combine($UserProfile.ProfilePath, 'NTUSER.DAT')
        $HiveRootKey       = $null
        if (-not [TaskbarPin]::AcquirePinMutex(15000)) { throw 'another run of this script is working on the pins' }
        try {
            for ($AttemptNumber = 1; -not $HiveRootKey; $AttemptNumber++) {
                $LoadedHiveRegistryPath = $UserProfile.SID
                if ($UserProfile.SID -ne 'Default' -and (Test-RegistrySubKeyExists ([Microsoft.Win32.Registry]::Users) $UserProfile.SID)) { break }
                if (-not [IO.File]::Exists($NtUserDatFilePath)) { throw "NTUSER.DAT not found at '$NtUserDatFilePath'" }
                $LoadedHiveRegistryPath = "TempPin_$($UserProfile.SID)"
                $HiveLoadError          = [TaskbarPin]::LoadUserHive($LoadedHiveRegistryPath, $NtUserDatFilePath)
                if ($HiveLoadError -eq 0) { $HiveRootKey = [Microsoft.Win32.Registry]::Users.OpenSubKey($LoadedHiveRegistryPath) }
                if ($HiveRootKey) { }
                elseif (0, 5, 32 -contains $HiveLoadError -and $AttemptNumber -lt 40) { [TaskbarPin]::WaitForHives(250) }
                else { throw "NTUSER.DAT could not be loaded : $((New-Object ComponentModel.Win32Exception($HiveLoadError)).Message) (error $HiveLoadError)" }
            }
            $TaskBandKeyHandle = [Microsoft.Win32.Registry]::Users.OpenSubKey("$LoadedHiveRegistryPath\$TaskBandRegistrySubKey", $true)
            if (-not $TaskBandKeyHandle -and $CreateKey) { $TaskBandKeyHandle = [Microsoft.Win32.Registry]::Users.CreateSubKey("$LoadedHiveRegistryPath\$TaskBandRegistrySubKey") }
            if ($TaskBandKeyHandle) {
                try {
                    $ProfileTaskBarDirectory = Get-ProfileTaskBarDirectory $LoadedHiveRegistryPath $UserProfile
                    Assert-ProfileWithoutLinks $UserProfile.ProfilePath $ProfileTaskBarDirectory
                    Invoke-PinListAction $ActionToPerform $TaskBandKeyHandle $ProfileTaskBarDirectory $false
                } finally { $TaskBandKeyHandle.Close(); $TaskBandKeyHandle = $null }
            }
        } finally {
            if ($HiveRootKey) {
                $HiveRootKey.Close()
                [GC]::Collect(); [GC]::WaitForPendingFinalizers()
                $null = [TaskbarPin]::UnloadUserHive($LoadedHiveRegistryPath)
            }
            [TaskbarPin]::ReleasePinMutex()
        }
    }
    function Write-ProfileSkipped {
        param($UserProfile, [string]$Reason)
        Write-Console "  [!] Profile skipped : $($UserProfile.ProfilePath) ($Reason)" -Color Yellow
        Write-Console "    [profile] Skipped : $Reason" 'Yellow'
    }
    function Add-QuickLaunchShortcut {
        param($PinSource, [string]$ShortcutDirectory)
        $SourceShortcut  = [TaskbarPin]::ReadShortcut($PinSource.ShortcutPath)
        $PinnedFileName  = $PinSource.ShortcutFileName
        $IsAlreadyPinned = $false
        for ($NameSuffix = 2; [IO.File]::Exists([IO.Path]::Combine($ShortcutDirectory, $PinnedFileName)); $NameSuffix++) {
            $PinnedShortcut  = [TaskbarPin]::ReadShortcut([IO.Path]::Combine($ShortcutDirectory, $PinnedFileName))
            $IsAlreadyPinned = -not $PinnedShortcut.IsDamaged -and $PinnedShortcut.TargetPath -eq $SourceShortcut.TargetPath -and $PinnedShortcut.Arguments -eq $SourceShortcut.Arguments
            if ($IsAlreadyPinned -or -not (Test-ShortcutTargetExists $PinnedShortcut)) { break }
            $PinnedFileName = "$([IO.Path]::GetFileNameWithoutExtension($PinSource.ShortcutFileName)) ($NameSuffix).lnk"
        }
        if (-not $IsAlreadyPinned -or $PinSource.IsGivenShortcut) {
            Remove-ShortcutFile ([IO.Path]::Combine($ShortcutDirectory, $PinnedFileName))
            Copy-ShortcutFile $PinSource.ShortcutPath ([IO.Path]::Combine($ShortcutDirectory, $PinnedFileName))
        }
        return @{ ShortcutFileName = $PinnedFileName; IsAlreadyPinned = $IsAlreadyPinned }
    }
    function Get-ProfileQuickLaunchDirectory {
        param($UserProfile)
        $ProfileQuickLaunchDirectory = [IO.Path]::Combine($UserProfile.RoamingAppData, $QuickLaunchRelativeAppDataPath)
        Assert-ProfileWithoutLinks $UserProfile.ProfilePath $ProfileQuickLaunchDirectory
        return $ProfileQuickLaunchDirectory
    }
    function ConvertTo-QuotedList {
        param([string[]]$Texts)
        return @($Texts | Where-Object { $_ } | Select-Object -First 40 | ForEach-Object { "'$($_ -replace "['\u2018-\u201B]", '$0$0')'" }) -join ', '
    }
    function Update-OtherSessionTaskbar {
        param([string]$ProfileSID, [string[]]$ShortcutsToReload, $UnpinResults)
        $VolatileEnvironmentKey = [Microsoft.Win32.Registry]::Users.OpenSubKey("$ProfileSID\Volatile Environment")
        if (-not $VolatileEnvironmentKey) { return }
        $UserSessionIds = @($VolatileEnvironmentKey.GetSubKeyNames() | Where-Object { $_ -match '^\d+$' -and [int]$_ -ne $CurrentProcessSessionId })
        $VolatileEnvironmentKey.Close()
        if ($UserSessionIds.Count -eq 0) { return }
        if ($CurrentUserSecurityIdentifier -ne $SystemAccountSID) { return }
        $RemovedPins    = @($UnpinResults | Where-Object { $_.ShortcutPath -and $_.ApplicationId })
        $NotifierScript = "Add-Type -TypeDefinition '$($TaskbarNotifierSource -replace '(?m)^\s*(//.*\n)?' -replace "'", "''")'`r`n"
        if ($RemovedPins.Count -gt 0) { $NotifierScript += "[TaskbarNotifier]::NotifyShortcutsRemoved(@($(ConvertTo-QuotedList @($RemovedPins | ForEach-Object { $_.ShortcutPath }))), @($(ConvertTo-QuotedList @($RemovedPins | ForEach-Object { $_.ApplicationId }))), `$null)`r`n" }
        $NotifierScript += "[TaskbarNotifier]::SendPinNotify()`r`n"
        if ($ShortcutsToReload) { $NotifierScript += "foreach (`$Path in @($(ConvertTo-QuotedList $ShortcutsToReload))) { [TaskbarNotifier]::NotifyShortcutChanged(`$Path) }" }
        $NotifierCommand = "`"$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -NonInteractive -Command `"$($NotifierScript -replace '(\\*)"', '$1$1\"')`""
        foreach ($UserSessionId in $UserSessionIds) {
            $null = [TaskbarPin]::StartInSession([int]$UserSessionId, $NotifierCommand)
        }
    }
    #region UNPIN HELPERS
    function Get-PinnedItems {
        param($PinList, [bool]$IsOwnerSession, [string]$PinnedShortcutDirectory)
        $PinnedItems     = @()
        $FolderShortcuts = @()
        $ShortcutsByPath = @{}
        $ListedPaths     = @{}
        if ([IO.Directory]::Exists($PinnedShortcutDirectory)) {
            $FolderShortcuts = @([TaskbarPin]::GetLnkCatalog($PinnedShortcutDirectory, $false, 0))
            foreach ($FolderShortcut in $FolderShortcuts) { $ShortcutsByPath[$FolderShortcut.LnkPath] = $FolderShortcut }
        }
        $EntryCount = 0
        if ($PinList) { $EntryCount = $PinList.Count }
        for ($EntryIndex = 0; $EntryIndex -lt $EntryCount; $EntryIndex++) {
            $PinnedEntry = $PinList.GetEntry($EntryIndex)
            if ([TaskbarPin]::IsRetiredEntry($PinnedEntry)) { continue }
            $PinnedItem = @{ EntryIndex = $EntryIndex; ShortcutPath = Get-EntryShortcutPath $PinnedEntry $IsOwnerSession $PinnedShortcutDirectory; Shortcut = $null; Names = @(); ApplicationIds = @([TaskbarPin]::GetEntryAppId($PinnedEntry)) }
            if ($PinnedItem.ShortcutPath) {
                $ListedPaths[$PinnedItem.ShortcutPath] = $true
                $PinnedItem.Shortcut = $ShortcutsByPath[$PinnedItem.ShortcutPath]
                if (-not $PinnedItem.Shortcut) { $PinnedItem.Shortcut = [TaskbarPin]::ReadShortcut($PinnedItem.ShortcutPath) }
            } else { $PinnedItem.Names += [TaskbarPin]::ToSearchName([TaskbarPin]::GetEntryDisplayName($PinnedEntry)) }
            $PinnedItems += $PinnedItem
        }
        foreach ($FolderShortcut in $FolderShortcuts) {
            if (-not $ListedPaths.ContainsKey($FolderShortcut.LnkPath)) { $PinnedItems += @{ EntryIndex = -1; ShortcutPath = $FolderShortcut.LnkPath; Shortcut = $FolderShortcut; Names = @(); ApplicationIds = @() } }
        }
        foreach ($PinnedItem in $PinnedItems) {
            if ($PinnedItem.Shortcut) {
                $PinnedItem.Names          += $PinnedItem.Shortcut.SearchName, (Get-TranslatedName $PinnedItem.Shortcut)
                $PinnedItem.ApplicationIds += $PinnedItem.Shortcut.Aumid
            }
            $PinnedItem.Names          = @($PinnedItem.Names | Where-Object { $_ })
            $PinnedItem.ApplicationIds = @($PinnedItem.ApplicationIds | Where-Object { $_ } | Select-Object -Unique)
            $PinnedItem.SearchTexts    = @($PinnedItem.Names) + @($PinnedItem.ApplicationIds | ForEach-Object { [TaskbarPin]::ToSearchName($_) })
            if ($PinnedItem.Shortcut -and $PinnedItem.Shortcut.TargetPath -and -not ($PinnedItem.Shortcut.Arguments -and (Test-ProgramPath $PinnedItem.Shortcut.TargetPath))) {
                $TargetFileName          = [TaskbarPin]::ToSearchName(($PinnedItem.Shortcut.TargetPath -replace '^.*[\\/]', ''))
                $PinnedItem.SearchTexts += $TargetFileName, ($TargetFileName -replace '\.(exe|com|msc|cpl|bat|cmd|ps1|vbs|js|wsf|jar|pyw?)$', '')
            }
        }
        return $PinnedItems
    }
    function New-UnpinRule { return @{ NamePatterns = @(); TargetPatterns = @(); Items = @(); ApplicationIds = @(); OtherNames = @() } }
    function Add-UnpinItem {
        param($UnpinRule, [string]$ItemPath)
        Initialize-NativeHelper
        if ($ItemPath.Length -gt 3) { $ItemPath = $ItemPath.TrimEnd('\', '/') }
        $ItemExtension   = [IO.Path]::GetExtension($ItemPath)
        $ItemIsDirectory = [IO.Directory]::Exists($ItemPath)
        if ($ItemExtension -eq '.lnk' -and -not $ItemIsDirectory) {
            $UnpinRule.OtherNames += [IO.Path]::GetFileNameWithoutExtension($ItemPath)
            if (-not [IO.File]::Exists($ItemPath)) { return }
            $GivenShortcut = [TaskbarPin]::ReadShortcut($ItemPath)
            if ($GivenShortcut.TargetPath) { $UnpinRule.Items += @{ TargetPath = $GivenShortcut.TargetPath; Arguments = $GivenShortcut.Arguments } }
            else { $UnpinRule.ApplicationIds += Get-ShortcutFallbackAppId $ItemPath }
            $UnpinRule.ApplicationIds += $GivenShortcut.Aumid, [TaskbarPin]::GetShortcutAppId($ItemPath)
            return
        }
        $UnpinRule.Items += @{ TargetPath = $ItemPath; Arguments = '' }
        $UnpinRule.ApplicationIds += $ItemPath
        if ($ItemIsDirectory -or -not $ItemExtension) { $UnpinRule.Items += @{ TargetPath = [IO.Path]::Combine($env:SystemRoot, 'explorer.exe'); Arguments = "`"$ItemPath`"" } }
        if ($ItemIsDirectory) { return }
        if ($ItemExtension -eq '.cpl') {
            $UnpinRule.Items += @{ TargetPath = [IO.Path]::Combine($env:SystemRoot, 'System32\rundll32.exe'); Arguments = "shell32.dll,Control_RunDLL `"$ItemPath`"" }
            $CplControlPanelMatch = Resolve-CplControlPanelItem $ItemPath
            if ($CplControlPanelMatch) { $UnpinRule.ApplicationIds += $CplControlPanelMatch.Path; $UnpinRule.OtherNames += $CplControlPanelMatch.Name }
        }
        if ($ItemExtension -eq '.exe' -and [IO.File]::Exists($ItemPath)) {
            $ReplacedProgramTarget = New-ReplacedProgramTarget $ItemPath
            if ($ReplacedProgramTarget) {
                $UnpinRule.ApplicationIds += $ReplacedProgramTarget.ApplicationId
                $UnpinRule.OtherNames     += $ReplacedProgramTarget.DisplayName
                if ($ReplacedProgramTarget.ResolvedPath) { Add-UnpinItem $UnpinRule $ReplacedProgramTarget.ResolvedPath }
            } else {
                $ProgramShortcut = Find-ProgramShortcut $ItemPath
                if ($ProgramShortcut) { $UnpinRule.ApplicationIds += $ProgramShortcut.Aumid; $UnpinRule.OtherNames += [TaskbarPin]::GetShellDisplayName($ProgramShortcut.LnkPath) }
            }
            try { $UnpinRule.OtherNames += [Diagnostics.FileVersionInfo]::GetVersionInfo($ItemPath).FileDescription } catch { }
        }
        $UnpinRule.OtherNames += [IO.Path]::GetFileNameWithoutExtension($ItemPath)
        $PlainShortcutPath = Get-TemporaryShortcutPath 'Item.lnk'
        if ([TaskbarPin]::CreateFileShortcut($PlainShortcutPath, $ItemPath, '', '', '')) { $UnpinRule.ApplicationIds += [TaskbarPin]::GetShortcutAppId($PlainShortcutPath) }
    }
    function Add-UnpinTarget {
        param($UnpinRule, $FoundTarget)
        if     ($FoundTarget.Aumid)               { $UnpinRule.ApplicationIds += $FoundTarget.Aumid }
        elseif ($FoundTarget.ReplacedProgramPath) { Add-UnpinItem $UnpinRule $FoundTarget.ReplacedProgramPath }
        elseif ($FoundTarget.ProgramPath)         { Add-UnpinItem $UnpinRule $FoundTarget.ProgramPath }
        elseif ($FoundTarget.ShellItem)           { $UnpinRule.ApplicationIds += $FoundTarget.ApplicationId }
        else                                      { Add-UnpinItem $UnpinRule $FoundTarget.ResolvedPath }
        if ($FoundTarget.DisplayName) { $UnpinRule.OtherNames += $FoundTarget.DisplayName }
    }
    function Get-UnpinRule {
        param([string]$InputItem, $CurrentPinnedItems)
        $UnpinRule = New-UnpinRule
        if ($InputItem.StartsWith('shell:AppsFolder\', [StringComparison]::OrdinalIgnoreCase)) {
            $UnpinRule.NamePatterns += [TaskbarPin]::ToSearchName($InputItem.Substring(17))
        } elseif ($InputItem -match $ShellItemName) {
            foreach ($FoundTarget in @(Resolve-PinInput $InputItem)) { Add-UnpinTarget $UnpinRule $FoundTarget }
        } elseif ($InputItem -match '[*?]' -and $InputItem -notmatch '[/\\]') {
            $UnpinRule.NamePatterns += [TaskbarPin]::ToSearchName($InputItem)
        } elseif ($InputItem -match '[*?]') {
            $TargetPattern = $InputItem.Replace('/', '\')
            if ($TargetPattern -notmatch '[*?].*\\') { try { $TargetPattern = [IO.Path]::Combine([IO.Path]::GetFullPath([IO.Path]::Combine($PWD.ProviderPath, [IO.Path]::GetDirectoryName($TargetPattern))), [IO.Path]::GetFileName($TargetPattern)) } catch { } }
            $UnpinRule.TargetPatterns += $TargetPattern -replace '([\[\]`])', '`$1'
            foreach ($ResolvedItemPath in @(Resolve-FilesystemInput $InputItem)) {
                $ReplacedProgramTarget = $null
                if     ($ResolvedItemPath -like '*.lnk') { Add-UnpinItem $UnpinRule $ResolvedItemPath }
                elseif ($ResolvedItemPath -like '*.exe') { $ReplacedProgramTarget = New-ReplacedProgramTarget $ResolvedItemPath }
                if     ($ReplacedProgramTarget.ResolvedPath) { Add-UnpinItem $UnpinRule $ReplacedProgramTarget.ResolvedPath }
                elseif ($ReplacedProgramTarget)              { $UnpinRule.ApplicationIds += $ReplacedProgramTarget.ApplicationId }
            }
        } elseif ($InputItem -match '[/\\]') {
            $ResolvedItemPath = Resolve-FilesystemInput $InputItem | Select-Object -First 1
            if (-not $ResolvedItemPath) { try { $ResolvedItemPath = [IO.Path]::GetFullPath([IO.Path]::Combine($PWD.ProviderPath, $InputItem)) } catch { $ResolvedItemPath = $InputItem } }
            Add-UnpinItem $UnpinRule $ResolvedItemPath
            $UnpinRule.ApplicationIds += $InputItem
        } else {
            $UnpinRule.NamePatterns += [System.Management.Automation.WildcardPattern]::Escape([TaskbarPin]::ToSearchName($InputItem))
            if ($InputItem -match '\.(exe|msc|cpl|lnk)$') { $UnpinRule.NamePatterns += [System.Management.Automation.WildcardPattern]::Escape([TaskbarPin]::ToSearchName([IO.Path]::GetFileNameWithoutExtension($InputItem))) }
            $ResolvedItemPath = Resolve-FilesystemInput $InputItem | Select-Object -First 1
            if ($ResolvedItemPath) { Add-UnpinItem $UnpinRule $ResolvedItemPath }
            if ($AllUsers -or @(Select-PinnedItems $CurrentPinnedItems @($UnpinRule)).Count -eq 0) { foreach ($FoundTarget in @(Resolve-PinInput $InputItem)) { Add-UnpinTarget $UnpinRule $FoundTarget } }
        }
        foreach ($PatternListName in 'NamePatterns', 'TargetPatterns') {
            $UnpinRule[$PatternListName] = @(foreach ($UnpinPattern in $UnpinRule[$PatternListName]) { try { $null = ('' -like $UnpinPattern); $UnpinPattern } catch { [System.Management.Automation.WildcardPattern]::Escape($UnpinPattern) } })
        }
        $UnpinRule.ApplicationIds = @($UnpinRule.ApplicationIds | Where-Object { $_ } | Select-Object -Unique)
        $UnpinRule.OtherNames     = @($UnpinRule.OtherNames | Where-Object { $_ } | ForEach-Object { [TaskbarPin]::ToSearchName((ConvertTo-ShortcutName $_)) } | Select-Object -Unique)
        return $UnpinRule
    }
    function Test-UnpinRule {
        param($PinnedItem, $UnpinRule)
        $TargetPath = ''
        if ($PinnedItem.Shortcut) { $TargetPath = [string]$PinnedItem.Shortcut.TargetPath }
        foreach ($NamePattern in $UnpinRule.NamePatterns) {
            foreach ($SearchText in $PinnedItem.SearchTexts) { if ($SearchText -like $NamePattern) { return $true } }
            foreach ($ApplicationId in $PinnedItem.ApplicationIds) { if (Test-WindowsApplicationName $ApplicationId $NamePattern) { return $true } }
        }
        if ($TargetPath) {
            foreach ($TargetPattern in $UnpinRule.TargetPatterns) { if ($TargetPath -like $TargetPattern) { return $true } }
            foreach ($UnpinItem in $UnpinRule.Items) {
                if ($TargetPath -eq $UnpinItem.TargetPath -and (-not (Test-ProgramPath $TargetPath) -or $PinnedItem.Shortcut.Arguments.Replace('"', '') -eq $UnpinItem.Arguments.Replace('"', ''))) { return $true }
            }
        }
        foreach ($ApplicationId in $UnpinRule.ApplicationIds) { if ($PinnedItem.ApplicationIds -contains $ApplicationId) { return $true } }
        return $false
    }
    function Select-PinnedItems {
        param($PinnedItems, $UnpinRules)
        $SelectedItems = @()
        foreach ($UnpinRule in $UnpinRules) {
            $MatchingItems = @($PinnedItems | Where-Object { $_ -and (Test-UnpinRule $_ $UnpinRule) })
            if ($MatchingItems.Count -eq 0 -and $UnpinRule.OtherNames.Count -gt 0) {
                $ItemFileNames = @($UnpinRule.Items | ForEach-Object { $_.TargetPath -replace '^.*[\\/]', '' })
                $MatchingItems = @($PinnedItems | Where-Object {
                    $CandidateItem = $_
                    $CandidateItem -and @($CandidateItem.Names | Where-Object { $UnpinRule.OtherNames -contains $_ }).Count -and
                    -not ($CandidateItem.Shortcut -and $CandidateItem.Shortcut.TargetPath -and $ItemFileNames -contains ($CandidateItem.Shortcut.TargetPath -replace '^.*[\\/]', ''))
                })
            }
            foreach ($MatchingItem in $MatchingItems) { if ($SelectedItems -notcontains $MatchingItem) { $SelectedItems += $MatchingItem } }
        }
        return $SelectedItems
    }
    function Remove-PinnedItems {
        param($RegistryKeyHandle, $UnpinRules, [bool]$IsOwnerSession, [string]$PinnedShortcutDirectory, [string]$OtherShortcutDirectory)
        $PinListState = $null
        $PinList      = $null
        if ($RegistryKeyHandle) { $PinListState = Read-TaskbandPinList $RegistryKeyHandle $IsOwnerSession $PinnedShortcutDirectory; $PinList = $PinListState.PinList }
        $SelectedItems = @(Select-PinnedItems @(Get-PinnedItems $PinList $IsOwnerSession $PinnedShortcutDirectory) $UnpinRules)
        foreach ($SelectedItem in @($SelectedItems | Where-Object { $_.EntryIndex -ge 0 } | Sort-Object { $_.EntryIndex } -Descending)) { $PinList.RemoveAt($SelectedItem.EntryIndex) }
        if ($PinListState) { $null = Save-TaskbandPinList $RegistryKeyHandle $PinListState }
        $UnpinResults = @()
        foreach ($SelectedItem in $SelectedItems) {
            $UnpinResult = @{ Label = ''; FileIsLeft = $false; ShortcutPath = $SelectedItem.ShortcutPath; ApplicationId = '' }
            if ($SelectedItem.EntryIndex -ge 0) { $UnpinResult.ApplicationId = [string]$SelectedItem.ApplicationIds[0] }
            if ($SelectedItem.ShortcutPath) { $UnpinResult.Label = [IO.Path]::GetFileName($SelectedItem.ShortcutPath) } else { $UnpinResult.Label = @($SelectedItem.Names + $SelectedItem.ApplicationIds)[0] }
            if ($SelectedItem.ShortcutPath -and $PinnedShortcutDirectory, $OtherShortcutDirectory -contains [IO.Path]::GetDirectoryName($SelectedItem.ShortcutPath)) {
                try { Remove-ShortcutFile $SelectedItem.ShortcutPath } catch { $UnpinResult.FileIsLeft = $true }
            }
            $UnpinResults += $UnpinResult
        }
        return $UnpinResults
    }
    try {
    #region UNPIN FLOW
    if ($Unpin) {
        Write-Banner 'UNPIN' 'DarkRed' "$Pin$(if ($AllUsers) { ' (AllUsers)' })"
        Initialize-NativeHelper
        $PrimaryShortcutDirectory = $TaskBarPinnedDirectory
        $PrimaryUserHasPins       = $TaskBarDirectoryExists -or $TaskBandRegistryKeyExists
        if ($TaskbarUsesQuickLaunch) { $PrimaryShortcutDirectory = $QuickLaunchDirectory; $PrimaryUserHasPins = $QuickLaunchDirectoryExists }
        if (-not $PrimaryUserHasPins -and -not $AllUsers) {
            Write-Console "  [!] No pinned items for this account" -Color Yellow
            return
        }
        $PrimaryListIsUsed  = $TaskBandRegistryKeyExists -and -not $TaskbarUsesQuickLaunch
        $CurrentPinnedItems = @()
        if ($PrimaryUserHasPins) {
            $CurrentPinList = $null
            if ($PrimaryListIsUsed) {
                $TaskBandRegistryKey = Open-EffectiveTaskbandKey $false
                if ($TaskBandRegistryKey) { try { $CurrentPinList = (Read-TaskbandPinList $TaskBandRegistryKey (-not $IsRunningCrossUser) $PrimaryShortcutDirectory).PinList } finally { $TaskBandRegistryKey.Close() } }
            }
            $CurrentPinnedItems = @(Get-PinnedItems $CurrentPinList (-not $IsRunningCrossUser) $PrimaryShortcutDirectory)
        }
        $UnpinRules = @(foreach ($InputItem in $ParsedInputItems) {
            $UnpinRule = Get-UnpinRule $InputItem $CurrentPinnedItems
            $UnpinRule
        })
        $UnpinResults = @()
        if ($PrimaryUserHasPins) {
            $SomethingAnswers = @(Select-PinnedItems $CurrentPinnedItems $UnpinRules).Count -gt 0
            if ($SomethingAnswers -and $PrimaryListIsUsed) {
                try { [TaskbarPin]::WaitForNewButtons() } catch { }
                $UnpinResults = @(Invoke-WithTaskbandKey { param($TaskBandRegistryKey) Remove-PinnedItems $TaskBandRegistryKey $UnpinRules (-not $IsRunningCrossUser) $PrimaryShortcutDirectory })
            } elseif ($SomethingAnswers) { $UnpinResults = @(Remove-PinnedItems $null $UnpinRules $true $PrimaryShortcutDirectory) }
            if ($UnpinResults.Count -gt 0) {
                $RemovedPins = @($UnpinResults | Where-Object { $_.ShortcutPath -and $_.ApplicationId })
                if ($RemovedPins.Count -gt 0) {
                    try {
                        $OtherShortcuts = $null
                        if ($IsRunningCrossUser) {
                            $OpenApplicationIds = @([TaskbarPin]::GetWindowAppIds())
                            $OtherShortcuts     = [string[]]@($RemovedPins | ForEach-Object { if ($OpenApplicationIds -contains $_.ApplicationId -and -not (Test-PackagedApplicationId $_.ApplicationId)) { [string](Find-ApplicationShortcut $_.ApplicationId) } else { '' } })
                        }
                        [TaskbarPin]::NotifyShortcutsRemoved(@($RemovedPins | ForEach-Object { $_.ShortcutPath }), @($RemovedPins | ForEach-Object { $_.ApplicationId }), $OtherShortcuts)
                    } catch { }
                }
                [TaskbarPin]::SendPinNotify()
            }
        }
        if ($AllUsers) {
            foreach ($UserProfile in @(Get-UserProfiles)) {
                $ProfileUnpinResults = @()
                try {
                    if ($TaskbarUsesQuickLaunch) { $ProfileUnpinResults = @(Remove-PinnedItems $null $UnpinRules $false (Get-ProfileQuickLaunchDirectory $UserProfile)) }
                    else { $ProfileUnpinResults = @(Invoke-WithOfflineHive $UserProfile $false {
                        param($OfflineRegistryKey, $ProfileTaskBarDirectory)
                        $LocalTaskBarDirectory = [IO.Path]::Combine($UserProfile.RoamingAppData, $TaskBarRelativeAppDataPath)
                        if ($LocalTaskBarDirectory -ne $ProfileTaskBarDirectory) { Assert-ProfileWithoutLinks $UserProfile.ProfilePath $LocalTaskBarDirectory }
                        Remove-PinnedItems $OfflineRegistryKey $UnpinRules $false $ProfileTaskBarDirectory $LocalTaskBarDirectory
                    }) }
                } catch { Write-ProfileSkipped $UserProfile $_.Exception.Message }
                $UnpinResults += $ProfileUnpinResults
                if ($ProfileUnpinResults.Count -gt 0) { Update-OtherSessionTaskbar $UserProfile.SID @() $ProfileUnpinResults }
            }
            [TaskbarPin]::WaitForSessions()
        }
        if ($UnpinResults.Count -eq 0) {
            Write-Console "  [!] No pinned items match" -Color Yellow
            Write-Console ""; return
        }
        foreach ($UnpinnedLabel in @($UnpinResults | ForEach-Object { $_.Label } | Select-Object -Unique)) { Write-Console "  [-] $UnpinnedLabel" -Color Cyan }
        $UnpinFailedDeleteCount = @($UnpinResults | Where-Object { $_.FileIsLeft }).Count
        if ($UnpinFailedDeleteCount -gt 0) {
            Write-Banner 'FAIL' 'DarkRed' "$UnpinFailedDeleteCount item(s) could not be deleted"
            return
        }
        Write-Banner 'OK' 'DarkGreen' "Unpinned $($UnpinResults.Count) item(s)$(if ($AllUsers) { ' (AllUsers)' })"
        return
    }
    #region PIN : RESOLVE INPUT
    Write-Banner 'PIN' 'DarkBlue' "$Pin$(if ($AllUsers) { ' (AllUsers)' })"
    $ResolvedPinTargets     = @()
    $AlreadyResolvedTargets = @{}
    $PinFailures            = @()
    foreach ($InputItem in $ParsedInputItems) {
        try { $FoundPinTargets = @(Resolve-PinInput $InputItem) }
        catch { $PinFailures += "$InputItem ($($_.Exception.Message))"; continue }
        if ($FoundPinTargets.Count -eq 0) {
            Write-Console "  [!] Not found : $InputItem$(if ($script:ClosestNames.Count -gt 0) { " (its name is a part of : $(@($script:ClosestNames | Select-Object -First 5) -join ', '))" })" -Color Yellow
        }
        foreach ($FoundPinTarget in $FoundPinTargets) {
            $TargetIdentity = Get-TargetIdentity $FoundPinTarget
            if ($AlreadyResolvedTargets.ContainsKey($TargetIdentity)) { continue }
            $AlreadyResolvedTargets[$TargetIdentity] = $true
            $ResolvedPinTargets += $FoundPinTarget
        }
    }
    if ($ResolvedPinTargets.Count -eq 0 -and $PinFailures.Count -eq 0) {
        Write-Console "  [X] No items found to pin" -Color Red
        Write-Console ""
        return
    }
    #region PIN : SHORTCUTS TO PIN
    $PinSources             = @()
    $PreparedApplicationIds = @{}
    $SuccessfullyPinnedCount = 0
    if (-not $TaskbarUsesQuickLaunch -and -not $PrimaryUserHasPinList) {
        Write-Console "  [!] This account has no taskbar pin list$(if ($AllUsers) { ' : pinning for the other profiles only' })" -Color Yellow
    }
    if ($TaskbarUsesQuickLaunch -or $PrimaryUserHasPinList -or $AllUsers) {
        Write-Console "  [>] Preparing $($ResolvedPinTargets.Count) item(s)..." -Color DarkGray -NoNewline
        foreach ($PinTarget in $ResolvedPinTargets) {
            $TargetIdentity = Get-TargetIdentity $PinTarget
            try {
                $PinSource = New-PinSource $PinTarget
                if (-not $PinSource.ApplicationId -and -not $TaskbarUsesQuickLaunch) { throw 'it has no AppID and no target' }
            } catch {
                $PinFailures += "$TargetIdentity ($($_.Exception.Message))"
                continue
            }
            if ($PinSource.ApplicationId) {
                if ($PreparedApplicationIds.ContainsKey($PinSource.ApplicationId)) { continue }
                $PreparedApplicationIds[$PinSource.ApplicationId] = $PinSource.ShortcutFileName
            }
            $PinSources += $PinSource
        }
        Write-Console " done" -Color Green
    }
    #region PIN : PIN LIST
    if (-not $TaskbarUsesQuickLaunch -and $PinSources.Count -gt 0) {
        if ($PrimaryUserHasPinList) {
            $PrimaryPinResults = @()
            try {
                if (-not $TaskBarDirectoryExists) { $null = [IO.Directory]::CreateDirectory($TaskBarPinnedDirectory) }
                $PrimaryPinResults = @(Invoke-WithTaskbandKey { param($TaskBandRegistryKey) Add-PinnedItems $TaskBandRegistryKey $PinSources (-not $IsRunningCrossUser) $true $TaskBarPinnedDirectory $true })
            } catch {
                $PinListError = $_.Exception.Message
                $PinFailures += @($PinSources | ForEach-Object { "$($_.ShortcutFileName) ($PinListError)" })
            }
            $ChangedPinResults = @($PrimaryPinResults | Where-Object { $_.WasChanged -and $_.ShortcutPath })
            if ($ChangedPinResults.Count -gt 0) {
                [TaskbarPin]::RememberNewButtons(@($ChangedPinResults | ForEach-Object { $_.ShortcutPath }))
                [TaskbarPin]::SendPinNotify()
            }
            foreach ($PinResult in $PrimaryPinResults) {
                if (-not $PinResult.IsPinned) { $PinFailures += "$($PinResult.ShortcutFileName) ($($PinResult.FailureReason))"; continue }
                if ($PinResult.ShortcutPath -and ($PinResult.NeedsReload -or $IsRunningCrossUser)) {
                    [TaskbarPin]::NotifyShortcutChanged($PinResult.ShortcutPath)
                }
                if ($PinResult.WasChanged) { Write-Console "  [+] $($PinResult.ShortcutFileName)" -Color Cyan } else { Write-Console "  [=] $($PinResult.ShortcutFileName) (already pinned)" -Color DarkCyan }
                $SuccessfullyPinnedCount++
            }
            Write-Console ""
        }
        if ($AllUsers) {
            $AllUserProfiles = @(Get-UserProfiles)
            $AllUsersProfilesUpdatedCount = 0
            $ShortcutsPinnedInProfiles    = @{}
            $LastProfileError             = 'no other profile'
            foreach ($UserProfile in $AllUserProfiles) {
                try {
                    $ProfilePinResults = @(Invoke-WithOfflineHive $UserProfile $true {
                        param($OfflineRegistryKey, $ProfileTaskBarDirectory)
                        $EntriesAreRelative = $true
                        try { $null = [IO.Directory]::CreateDirectory($ProfileTaskBarDirectory) }
                        catch {
                            $EntriesAreRelative      = $false
                            $ProfileTaskBarDirectory = [IO.Path]::Combine($UserProfile.RoamingAppData, $TaskBarRelativeAppDataPath)
                            Assert-ProfileWithoutLinks $UserProfile.ProfilePath $ProfileTaskBarDirectory
                            $null = [IO.Directory]::CreateDirectory($ProfileTaskBarDirectory)
                        }
                        Add-PinnedItems $OfflineRegistryKey $PinSources $false $false $ProfileTaskBarDirectory $EntriesAreRelative
                    })
                } catch { $LastProfileError = $_.Exception.Message; Write-ProfileSkipped $UserProfile $LastProfileError; continue }
                foreach ($ProfilePinResult in $ProfilePinResults) {
                    if ($ProfilePinResult.IsPinned) { continue }
                    $LastProfileError = $ProfilePinResult.FailureReason
                    Write-Console "  [!] $($ProfilePinResult.ShortcutFileName) not pinned for $($UserProfile.ProfilePath) ($LastProfileError)" -Color Yellow
                }
                $ProfilePinnedResults = @($ProfilePinResults | Where-Object { $_.IsPinned })
                if ($ProfilePinnedResults.Count -eq 0) { continue }
                $AllUsersProfilesUpdatedCount++
                for ($ResultIndex = 0; $ResultIndex -lt $ProfilePinResults.Count; $ResultIndex++) { if ($ProfilePinResults[$ResultIndex].IsPinned) { $ShortcutsPinnedInProfiles[$PinSources[$ResultIndex].ShortcutFileName] = $true } }
                if (@($ProfilePinnedResults | Where-Object { $_.WasChanged }).Count -gt 0) { Update-OtherSessionTaskbar $UserProfile.SID @($ProfilePinnedResults | Where-Object { $_.NeedsReload } | ForEach-Object { $_.ShortcutPath }) }
            }
            [TaskbarPin]::WaitForSessions()
            if (-not $PrimaryUserHasPinList) {
                foreach ($PinSource in $PinSources) {
                    if (-not $ShortcutsPinnedInProfiles.ContainsKey($PinSource.ShortcutFileName)) { $PinFailures += "$($PinSource.ShortcutFileName) ($LastProfileError)"; continue }
                    Write-Console "  [+] $($PinSource.ShortcutFileName)" -Color Cyan
                    $SuccessfullyPinnedCount++
                }
            }
            Write-Console "  [*] AllUsers : $AllUsersProfilesUpdatedCount profile(s) updated" -Color DarkCyan
            Write-Console ""
        }
    }
    #region PIN : QUICK LAUNCH (VISTA)
    if ($TaskbarUsesQuickLaunch) {
        $QuickLaunchDirectories = @()
        if ($QuickLaunchDirectoryExists) { $QuickLaunchDirectories += $QuickLaunchDirectory }
        if ($AllUsers) {
            foreach ($UserProfile in @(Get-UserProfiles)) {
                try { $QuickLaunchDirectories += [IO.Directory]::CreateDirectory((Get-ProfileQuickLaunchDirectory $UserProfile)).FullName }
                catch { Write-ProfileSkipped $UserProfile $_.Exception.Message }
            }
        }
        foreach ($PinSource in $PinSources) {
            try {
                if ($QuickLaunchDirectories.Count -eq 0) { throw 'the Quick Launch directory does not exist' }
                $QuickLaunchResults = @(foreach ($PinDirectory in $QuickLaunchDirectories) { Add-QuickLaunchShortcut $PinSource $PinDirectory })
            } catch {
                $PinFailures += "$($PinSource.ShortcutFileName) ($($_.Exception.Message))"
                continue
            }
            if (@($QuickLaunchResults | Where-Object { -not $_.IsAlreadyPinned }).Count) { Write-Console "  [+] $($QuickLaunchResults[0].ShortcutFileName)" -Color Cyan } else { Write-Console "  [=] $($QuickLaunchResults[0].ShortcutFileName) (already pinned)" -Color DarkCyan }
            $SuccessfullyPinnedCount++
        }
    }
    #region FINAL STATUS
    foreach ($PinFailure in $PinFailures) { Write-Console "  [X] Not pinned : $PinFailure" -Color Red }
    if ($PinFailures.Count -gt 0) {
        Write-Banner 'FAIL' 'DarkRed' "$($PinFailures.Count) item(s) could not be pinned$(if ($SuccessfullyPinnedCount -gt 0) { ", $SuccessfullyPinnedCount pinned" })$(if ($AllUsers) { ' (AllUsers)' })"
        return
    }
    if ($SuccessfullyPinnedCount -gt 0) {
        $TaskbarPolicySubKey = 'Software\Policies\Microsoft\Windows\Explorer'
        if ((Get-RegistryText ([Microsoft.Win32.Registry]::Users) "$EffectivePrimaryUserSID\$TaskbarPolicySubKey" 'TaskbarNoPinnedList') -eq '1' -or (Get-RegistryText ([Microsoft.Win32.Registry]::LocalMachine) $TaskbarPolicySubKey 'TaskbarNoPinnedList') -eq '1') {
            Write-Console "  [!] A policy hides the pinned items of this taskbar (TaskbarNoPinnedList)" -Color Yellow
        }
        Write-Banner 'OK' 'DarkGreen' "Pinned $SuccessfullyPinnedCount item(s)$(if ($AllUsers) { ' (AllUsers)' })"
        return
    }
    Write-Banner 'FAIL' 'DarkRed' "No items could be pinned"
    return
    } finally { if ($script:TemporaryShortcutCount -gt 0) { try { [IO.Directory]::Delete($script:TemporaryShortcutRoot, $true) } catch { } } }
}

# SIG # Begin signature block
# MIIjQgYJKoZIhvcNAQcCoIIjMzCCIy8CAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCBtgeI+sBLfS9em
# K0EfA/XBGrzKtDO8iPHkubJ+yZSWjqCCDcowggbWMIIEvqADAgECAhBIhx2qURo9
# DzW+lpkouSS/MA0GCSqGSIb3DQEBCwUAMHUxCzAJBgNVBAYTAkdSMTcwNQYDVQQK
# DC5IZWxsZW5pYyBBY2FkZW1pYyBhbmQgUmVzZWFyY2ggSW5zdGl0dXRpb25zIENB
# MS0wKwYDVQQDDCRIQVJJQ0EgQ29kZSBTaWduaW5nIFJTQSBSb290IENBIDIwMjEw
# HhcNMjEwMzE5MDkyMTM0WhcNMzYwMzE1MDkyMTMzWjBoMQswCQYDVQQGEwJHUjE3
# MDUGA1UECgwuSGVsbGVuaWMgQWNhZGVtaWMgYW5kIFJlc2VhcmNoIEluc3RpdHV0
# aW9ucyBDQTEgMB4GA1UEAwwXSEFSSUNBIENvZGUgU2lnbmluZyBSU0EwggIiMA0G
# CSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQDfUCW6ir2aCBceDtMsUY5RNUO58QmM
# AoyFJgzi+H3wPEVQ8ITSyhRy+PgBxt86rQStcb3cxbaj/xvLIhJY8NO7sIpJjMXb
# HrsYRyMCU691CflRk68jZ/DzrvbtDQYdnvv4R8FGQtwsc8QZ5WziaRyG0vJ0qO/j
# b8uyq73/kBxhaujTeVh/Wr74s6ZomNKxy9gt0A8+fOb4Br0Uhlzcrcl5nV3E2FPp
# 8CF5Z4A7gnGcFPaTtBrWgmonW7q3dFiJp2OyFFUDAOrr9ZUJbSHKw8H0a5AQWREq
# CSlCNy9mobbIIwhXL1wJFCMhBYb0tKct7O/ABqfixQjPOCgAGKh0JTsZzq4myyF2
# MdQGIzFDOxt3mso9lg+T66KJdo3pXks/Tv322t5EiHqHeHXXUchNcTatAMQGx0qt
# qd2fihRNTPdVkw7pctADrGk8CKfHshIN2Q7dU6QRh5szEMX/uWjUZKCuA+8U9FU1
# aE/Ed1WtGQHz9kqD3QfI/SDff02SYPCFWqhkrgSIvknfTffD5T4c2jB6A0rGfxvW
# D+8HpkeVUEYK6Cw77vszpnz+i6TvnkmvxMiBzKf8Iopp2xvvjyjL8C+qa+IU4z6K
# U5GNlVY4VfLzZB2MENql8w4zomq1IVRO9/k6ZVcN0gcy+iwJa6tFhdtUqBM2A5dW
# AlEBqq5AFqG1zQIDAQABo4IBbTCCAWkwEgYDVR0TAQH/BAgwBgEB/wIBADAfBgNV
# HSMEGDAWgBS0ZBZI6PxaSzMpieuZQLkgtPZhGjBcBggrBgEFBQcBAQRQME4wTAYI
# KwYBBQUHMAKGQGh0dHA6Ly9yZXBvLmhhcmljYS5nci9jZXJ0cy9IQVJJQ0EtQ29k
# ZVNpZ25pbmctUm9vdC0yMDIxLVJTQS5jZXIwRAYDVR0gBD0wOzA5BgRVHSAAMDEw
# LwYIKwYBBQUHAgEWI2h0dHA6Ly9yZXBvLmhhcmljYS5nci9kb2N1bWVudHMvQ1BT
# MBMGA1UdJQQMMAoGCCsGAQUFBwMDMEoGA1UdHwRDMEEwP6A9oDuGOWh0dHA6Ly9j
# cmwuaGFyaWNhLmdyL0hBUklDQS1Db2RlU2lnbmluZy1Sb290LTIwMjEtUlNBLmNy
# bDAdBgNVHQ4EFgQUqew1FOtuZwUOxG0JDKByBiG0yi4wDgYDVR0PAQH/BAQDAgGG
# MA0GCSqGSIb3DQEBCwUAA4ICAQCFxToy2YA32LeW4gEX8moH4LIKqVz1MW67R38a
# LU9Tzox/qyoioA5uINwzgn+4vZBaiBSTkZlvVs0JEGuaE+/0LysWxt40olh0MRa2
# yVdCued32+kAqS6sb2KY1bhET+Ow9XbxPYiIdYRgDTMaI/SrIDIRW/BKe0SkWKBq
# yWEsW1Wp/S4IYi8dEx90PndZNerfuwifBwb9bYLTNyejc9Qryq0K8Xtw7WO6MbGw
# sb+HRuWb4zpvT12g7WJKrdIA7iTC577sC8H3ummjhcqBynUqrosaXhHNpzbcp4xG
# S5zCh80gtFsgHDF1p652jNvpci+AZ40+YWrvUd0vMFLSL1PLGx/hWOUmPW9rOdxI
# XHPnpEM3J6d2VhHf1tmtDoUyvpbn++3VzB57seVWedC900yIVf/65YfyTPb2s/mr
# U0RDHzGNXtacOoAOdtPMahSD0/cZHky/ib21KS1S7paqx6sAFZ/x7QvcKW9QpycJ
# 4b+XJduZBbFEgatYAyZRI/X8FVqMhNSsQNaqusGZSUKhKlrQ5nuV+aVD9C1pa/Cs
# ZE2BsvHtGCqXGyN4m1lSgHALecU07qPzRAEJAR2zFRYphmZdOdK6Ibrc7/A435OZ
# asztJvGpuJlEgbD3RodPZsr7wJ8yBJ3GXWQlPzjh/cHIlvaocD7PaXDQmrBWnTs5
# GSvDATCCBuwwggTUoAMCAQICEBw6LqlTWyPXYfr3cXAXou8wDQYJKoZIhvcNAQEL
# BQAwaDELMAkGA1UEBhMCR1IxNzA1BgNVBAoMLkhlbGxlbmljIEFjYWRlbWljIGFu
# ZCBSZXNlYXJjaCBJbnN0aXR1dGlvbnMgQ0ExIDAeBgNVBAMMF0hBUklDQSBDb2Rl
# IFNpZ25pbmcgUlNBMB4XDTI2MDkyODA1MzY0M1oXDTI3MDkyODA1MzY0M1owaDEL
# MAkGA1UEBhMCRlIxFTATBgNVBAcMDFNhaW50LUF1bsOoczEPMA0GA1UEBAwGR2ls
# bGV0MRQwEgYDVQQqDAtMZW8gQW50b25pbjEbMBkGA1UEAwwSTGVvIEFudG9uaW4g
# R2lsbGV0MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAuVPmpa86snLl
# x30vDPw+Y0Uw5LoKcY99gCfqnFTTIdBALrTvXoPrbhzW+R3IDcewwcdUbNDHiEiO
# Na5tzO9wFQH0apUs9AlxCRqZMZ9t+BXpTxMKZwDez/37gHAFkRNfHzuMDTzo/xif
# jOCoGaIecFT3ytazkI1FObG+KQ8JQ9l5E+sg8zo5x8qD8VkoFAUH/9nH++QBoYa0
# AXp+DuClJWhnrRwsxLQaVk3IkJTKNxXLTZPHO6t5Z83HQo1yOYx0Xhlrqq5bxk97
# T+wUlt8Rq9mwP09dlTTxjCPeb+n322/+GuGJL0X2lFtBz4FjTxTBWuS7GgovUC5a
# KfWsFjdx9175oHrO/KCzLUiZDhTETe2EHL/3ToyHG24GBFzhdk9l3oQ3zimOZduk
# mVzv9aSmcjmU9Mn1OJ6aaecb+39CX8WU0nM97qlHqKxSX0ZVWdsC7AwwPSlPP9sq
# UxkiZpdKewgQjIoG9nnNv8lpZZqH8yY/63OnRqT3S55svJJN9SxvZvCiKnI6vER2
# SEyxJAWe1rUJrH1bZDE1WTUXHxPIOjXwgcTmSU8Hsb78I7OiSNw3siKXVIe6ilE8
# Xq6jvFw67v7j6TqgYkp/1Xl80wh0OR7cZtFwGTtzuays2ceeWiW2paQbTGlJnfnC
# dpprswnKSOGCFxNWggwsNTucqItewucCAwEAAaOCAZAwggGMMAkGA1UdEwQCMAAw
# HwYDVR0jBBgwFoAUqew1FOtuZwUOxG0JDKByBiG0yi4wcQYIKwYBBQUHAQEEZTBj
# MD4GCCsGAQUFBzAChjJodHRwOi8vY3J0LmhhcmljYS5nci9IQVJJQ0EtQ29kZVNp
# Z25pbmctU3ViLVIxLmNlcjAhBggrBgEFBQcwAYYVaHR0cDovL29jc3AuaGFyaWNh
# LmdyMGIGA1UdIARbMFkwCAYGZ4EMAQQBMAgGBgQAj3oBAjBDBg0rBgEEAYHPEQEB
# AwICMDIwMAYIKwYBBQUHAgEWJGh0dHBzOi8vcmVwby5oYXJpY2EuZ3IvZG9jdW1l
# bnRzL0NQUzATBgNVHSUEDDAKBggrBgEFBQcDAzBDBgNVHR8EPDA6MDigNqA0hjJo
# dHRwOi8vY3JsLmhhcmljYS5nci9IQVJJQ0EtQ29kZVNpZ25pbmctU3ViLVIxLmNy
# bDAdBgNVHQ4EFgQUoBsMLYoDDmZ21Lta4WBeDoVnbDYwDgYDVR0PAQH/BAQDAgeA
# MA0GCSqGSIb3DQEBCwUAA4ICAQCXrQoZs4nsKGHzeEjnaWZSdMLqVcEzVTg9c/nq
# 9Rk+NokzU4RbgQFHXxNds8T5VxkYw3yEttowxnihzFCOrTlUvcdZz6rNTvCvssWU
# HzEEv3z9YrE6ztYpGPbYrHBabeMafqZ8gUVaTaB449RmlztB/sR53BLXGUGusUNS
# QOYePvva18gmBwFIt9tOtFpyq4FUQHwnlUTJmVTHOBjGYQSIdHIBlMc6YUq1FNJB
# okFv9/XeEGp58k7FgSxKxTPnDtG7Kj5kCBMMGIGgyNygfonD6mYlojWt5uzbSj5o
# LqgSaP1AzibOa/AjPSKkPv5nvKg7HVPJO2i7xUfsc998bQyx68lJF7F9j77EQqB5
# QQu3t5Q0kjhRW4WzED0yM+ifAFrY9bjTNXsD0Rzsw4/uFN67FEzV3yYTA4ZDqWIS
# 3AkKU7or0lo2byDLCY0q+WSFXHItgHt6nP7eZqixEVCHWBbzq7C5ZWHEn9X53R2r
# xtYJxB43O+samQ6cWax8aX8jPGUb0i5IT6LNZ0rWHWu1l4hsTZQOIqb+uDfTZDt7
# RNVyyrYv9y+J5iWQ5u9GdMfI6JwjEXmW4cFaM88s3NMAAw2GoGo870aHobhU7pkV
# EIHxxqiuojQzxr3GCNhUBAPxJ/IECBjO1G7L9hIlB/uJiTQQOp5gXijpVHeuyKCo
# F5QVDzGCFM4wghTKAgEBMHwwaDELMAkGA1UEBhMCR1IxNzA1BgNVBAoMLkhlbGxl
# bmljIEFjYWRlbWljIGFuZCBSZXNlYXJjaCBJbnN0aXR1dGlvbnMgQ0ExIDAeBgNV
# BAMMF0hBUklDQSBDb2RlIFNpZ25pbmcgUlNBAhAcOi6pU1sj12H693FwF6LvMA0G
# CWCGSAFlAwQCAQUAoIHEMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisG
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCBWKzRKQIb9
# 1CsSEhmyk0kXH1jowd2A1bNLIw+FQOy8UDBYBgorBgEEAYI3AgEMMUowSKAYgBYA
# UABpAG4ALQBUAGEAcwBrAGIAYQByoSyAKmh0dHBzOi8vZ2l0aHViLmNvbS9GcmVl
# bml0aWFsL1Bpbi1UYXNrYmFyIDANBgkqhkiG9w0BAQEFAASCAgAG6auPzCsfgs5N
# uS2XsXPMuj1mFX0obaz7iV/00uysauFm5qUzSGsYUgeBYAkoh3RHhTa863AMiqCC
# QWKbiYCFT+OiqqeDbcRzD+OCsL9XXBzqqCqWblxBZZh2fy/ExPHcNWO22ybr2oH0
# N51/2JJeVniXi0fmiRx74WtSSnclBi/7wPu6CVzCdUFBynxWfEQndSCC3PJCkRbp
# jxoarHAxPtpM2HM0F+b7wyf+RbSF4ya2N7FQG2UiEHNDu80QUfko/W+7eTlWcduH
# 0488X8sA2XasMQY5uU1i1mMVeURwhXdUB90yEnYn4C8SQjuFww5tPmLD375uQ3NP
# ZYuF6GGBJf0aSldwgm87qqtlJXsrRY+/NRaqLxXVfsIwMXeeVFj/xsCEamsgkIw6
# LkYpIxlhDSD6sK3sO3tsmLEBzHFwnp3PSaR/CQtd6j2UjnylyAkbT18tiLvMWOGw
# tiFZg+BRM846KJncR1bKhw0XPA8eGerhOgda7C/CRGdxy3X5HBJHEErKuQq0eHfd
# 0JvGRGMGnUDI8ab5d/CgA2tDT3ZcNS4/SlKMvDefk5GD4LeTxP7FdRegmNteWrVx
# 16LlR2IUNTHfFygogsXt4zsXHTmthpLS59i6mMMrNRR21h2Hli4ctk5D///EydA/
# bthUycw+T1fXuuErWLqIK+u9EDjIsaGCEVwwghFYBgorBgEEAYI3AwMBMYIRSDCC
# EUQGCSqGSIb3DQEHAqCCETUwghExAgEDMQ0wCwYJYIZIAWUDBAIBMHEGCyqGSIb3
# DQEJEAEEoGIEYDBeAgEBBgZngQwBBAIwMTANBglghkgBZQMEAgEFAAQgUaNbG18i
# 7woHLyKedRjuCwWZ9AdEucvkjFj0eQG0XVkCCGatotUPY2P+GA8yMDI3MDEwMTA3
# MjAzOVowAwIBAaCCDQUwggYZMIIEAaADAgECAhB/p30yeLzyharm8oZQ7KxyMA0G
# CSqGSIb3DQEBCwUAMHYxCzAJBgNVBAYTAkdSMTcwNQYDVQQKDC5IZWxsZW5pYyBB
# Y2FkZW1pYyBhbmQgUmVzZWFyY2ggSW5zdGl0dXRpb25zIENBMS4wLAYDVQQDDCVI
# QVJJQ0EgVGltZS1zdGFtcGluZyBDZXJ0aWZpY2F0ZXMgUlNBMB4XDTI2MTExMTEx
# NDA0M1oXDTM2MDUxMDExMjc1NFowTTELMAkGA1UEBhMCR1IxDzANBgNVBAoMBkhB
# UklDQTEtMCsGA1UEAwwkSEFSSUNBIFRpbWUtU3RhbXBpbmcgVW5pdCAyMDI2IFJT
# QSAyMIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAvIXbSasHR5rZs99k
# nnwjvlpKbrbRaicDGXXNC+c3jJ9u5oDVYHi4nW+HgWN0EC7zYzyEfmdse3XecCX5
# HSU2dfTJCU8TZmVWrPe2wPRrx4UcIBa2GOptN+KkRGbfYEVOpHbLeQUgk4U2P8YR
# NCLod3FoZLPfEyOeqv+58HfkPocShXksu1mxvYxw1qbChPliCX5sjWPsv+OWTZze
# Ural2BpJuQ9V8JhnISMVQSXgdNalivvJHcatMZK6STtWZo2CXTkYg0gonEalcHR4
# jFHbqUDf3zix2rH8WqOBl6UO9fpdac1jQtRsc8qQWREd7Qul1IfqkOw4eYIzw4y3
# gm3fIqptlToRGpT/e0Gw/M4crDzNPNupDG/nmNaHLcoRHGXzbSHWM04IZNxYVj1v
# xqzN9tiiql1YOl4YCYYCKtDdDTCDvQuEnY/mjzd6Z5Clvm24t82oH9jzAX562sj7
# ThSEYdKl2JH4g4RQLdRPAHnTJ5qEgH8vQkHgHsUMLAspkHKbAgMBAAGjggFKMIIB
# RjAfBgNVHSMEGDAWgBRdlf4Hnrv8F8sIJf2jd7d2Ga2CEjBGBggrBgEFBQcBAQQ6
# MDgwNgYIKwYBBQUHMAKGKmh0dHA6Ly9jcnQuaGFyaWNhLmdyL0hBUklDQS1UU0Et
# U3ViLVIxLmNlcjBXBgNVHSAEUDBOMAgGBmeBDAEEAjBCBgwrBgEEAYHPEQEBBgMw
# MjAwBggrBgEFBQcCARYkaHR0cHM6Ly9yZXBvLmhhcmljYS5nci9kb2N1bWVudHMv
# Q1BTMBYGA1UdJQEB/wQMMAoGCCsGAQUFBwMIMDsGA1UdHwQ0MDIwMKAuoCyGKmh0
# dHA6Ly9jcmwuaGFyaWNhLmdyL0hBUklDQS1UU0EtU3ViLVIxLmNybDAdBgNVHQ4E
# FgQUS7KEJJoPV1Agg/Sf02j/NKmki3EwDgYDVR0PAQH/BAQDAgeAMA0GCSqGSIb3
# DQEBCwUAA4ICAQAZ9onA/FX6ewyEfqA8XkDckYeKsgQmJMAC10ELg2Yo/dPHpeLR
# dNFlGq2gGm8IejpYXPdYC5QbQVuI6YlvbprntypDwhDJnEcQydRZ1V8b2Dd1xIYW
# wEQE3XMGfZ3EV2F3+2O8gddx7yJn9F0P+5Denyrz4rwm0c5KoVqRlypHgqSFWtoV
# jMDAlSzE5dOE3br/iBiiovIGWareCrM1nRti3/6qpQvy+Bx7Yeh9y52REcg6a88h
# vugupKnXhB3A0WeH5qQk0jz4oW3+Md6geGT+nmKHKN/zmVzPej7gmumJrJwZiZUd
# I/NQyWoMUGQXw3n58HxqUHY4Hg8d8j3ojLe0+tl0XfqCgQV1fMYQV012AHqeTDjj
# V1eUpk5RA/V1Mx9Qkv8PWA1RObLUmG6JVryNNlNiRIpExmX3QTgOR+bihKu6P70p
# T+5XTijIDd75EbI2xMtABcwuSwDOoYvLVqFRYMr8E3jX8p7GQZW5bSxFIGxJ7enp
# I/yeYWp57wzVK/dI+dhzltq04QEIpCAbP4NmMNEEZweS4k2ZnKn7O9o/PRqjV2ei
# HmAQd9iRmox/+lixdXCWuYv4F7dEB/A70bZtrBIi6bvneZwfYOdbU22d3pyJSW14
# A6IzzjzQFnJFf5a9YbmLtABf8dWEsz4Zp0qyq9mHrOAqjb5Z4KYelNcS6TCCBuQw
# ggTMoAMCAQICEEs5qTv+t2UZDsMNoI4tMS4wDQYJKoZIhvcNAQELBQAwdTELMAkG
# A1UEBhMCR1IxNzA1BgNVBAoMLkhlbGxlbmljIEFjYWRlbWljIGFuZCBSZXNlYXJj
# aCBJbnN0aXR1dGlvbnMgQ0ExLTArBgNVBAMMJEhBUklDQSBDb2RlIFNpZ25pbmcg
# UlNBIFJvb3QgQ0EgMjAyMTAeFw0yMTA1MTQxMTI3NTVaFw0zNjA1MTAxMTI3NTRa
# MHYxCzAJBgNVBAYTAkdSMTcwNQYDVQQKDC5IZWxsZW5pYyBBY2FkZW1pYyBhbmQg
# UmVzZWFyY2ggSW5zdGl0dXRpb25zIENBMS4wLAYDVQQDDCVIQVJJQ0EgVGltZS1z
# dGFtcGluZyBDZXJ0aWZpY2F0ZXMgUlNBMIICIjANBgkqhkiG9w0BAQEFAAOCAg8A
# MIICCgKCAgEAis/1wTq5V2H2fCUqcUMX2/mWsLk5GY/+OWiu2bOA6vvgBlf2I5iL
# +9hlxLDdfxh1ap5M4oXxpRwiip+mUhJHUNeeIGD53uHR+zbQ6hq22/O7B4zmfGIf
# /xyvHdDaz7vdwjW2lD1MkiTcJUWaJxs3RnD5TEAxYJuVhsQ3yNnRgIxhPN8aivFl
# u6PVr0Gr8gZTsDGNEaf9KaKcuHSCjoGFwoGdKJY0rxAaumrH7KtZH0v1wZobWS6B
# AewKcCLSwuXBwAXTMExsCrx/OAd8wGfslQbKWiELrZKJA4nNe6POKzk6AMkXRe7I
# q41uIqOBlxoxZKz99Wf6EAf1vn6Fu0Lw712OsgjMSyRpotBhJPBnqlajOP2mWlfC
# UeTSoUMovti+tsEaqHXvgDZVhATA5yjsFBewIyma8OmxcAZgd6VdA8bux+8DRuY5
# t4vb/ZRUXZrmSdr4ppq34r9RyY8UFqRnMFVULdHZnftcm6mNv11eZnI18DPoEYGq
# tFF5oMhhoIflb1AdyAmpCFJfLulKK64bEbCB3t8Hvdw3hwXQ8lMXMXBc+ZYj0qrT
# 3Ca3ObYpnM9HZeS6IVwgaoFvF2LqSXiLePMJ0vIXZvhE607L6507xQ6I0TQV5J4k
# ZEEMZVX+k8CPCEcsNh3BwHXVTF5rW2vMvKntxMN4/H1oImMHxMl0m/0CAwEAAaOC
# AW0wggFpMBIGA1UdEwEB/wQIMAYBAf8CAQAwHwYDVR0jBBgwFoAUtGQWSOj8Wksz
# KYnrmUC5ILT2YRowXAYIKwYBBQUHAQEEUDBOMEwGCCsGAQUFBzAChkBodHRwOi8v
# cmVwby5oYXJpY2EuZ3IvY2VydHMvSEFSSUNBLUNvZGVTaWduaW5nLVJvb3QtMjAy
# MS1SU0EuY2VyMEQGA1UdIAQ9MDswOQYEVR0gADAxMC8GCCsGAQUFBwIBFiNodHRw
# Oi8vcmVwby5oYXJpY2EuZ3IvZG9jdW1lbnRzL0NQUzATBgNVHSUEDDAKBggrBgEF
# BQcDCDBKBgNVHR8EQzBBMD+gPaA7hjlodHRwOi8vY3JsLmhhcmljYS5nci9IQVJJ
# Q0EtQ29kZVNpZ25pbmctUm9vdC0yMDIxLVJTQS5jcmwwHQYDVR0OBBYEFF2V/gee
# u/wXywgl/aN3t3YZrYISMA4GA1UdDwEB/wQEAwIBhjANBgkqhkiG9w0BAQsFAAOC
# AgEAg0BkM5csieF2jZHbZe6RNj6uJsNfJC7knDL92Gdv5noUH9v4gr3m0RFWDLFp
# rlNyxkB11+HZWb3tnbZEt5sc4IreEkX2waEwWblbOl0VMJGc2W6VtxaFdHYiVI73
# 3gaEJDGCTCrGamuHKKLXaWJw044ZwwGSR8PeLJvXlRmFuwY2mfvco66y+9ZEFpkx
# sz3QV13hdKNSMEbv1+cXKqYFl1u+1WiKg87Zlte5TnGo4kAEq+vziVhRk3yxvrMV
# wA1CuKoZn/VfV8hKKG5TCq4yjzF4B+Gn0YDSXeJlaSx5NqW/WfWN6X8zcX7M8RFp
# UoPjdH8eQpBKGOgmwOCAVc66SPui77DkILvnmgr+UbHzImgxfX/fgwRHiUFp6Brq
# yyG7kUksT5dhZJ56m5YTmEa9QHykuRVXbEP1mnHsohHF+q2FOaKd7OWKmiW+rOCD
# SOwBMZKCUk3IVz+XKUAu2UodY+SUd6eAs3ygtLd4AFLgbOoSBi2fH+TOZqUmFCOF
# 3D27HaM4XtIQ8wQTRte6/AuquALqw5/QtBUbA+s2w3X7/iuLlJukjXRqUc2BPdIz
# Uf2gE9+/rBpLpoqvCyhQnbCYoDs+J3IsOSp9tt1QY5mioRn7TzCEofuHEzeRhbPX
# S3r8O8wSq6l6iEy+vurrzdTo6g0aJg1IsUGXbY2bVI9Mqh4xggOfMIIDmwIBATCB
# ijB2MQswCQYDVQQGEwJHUjE3MDUGA1UECgwuSGVsbGVuaWMgQWNhZGVtaWMgYW5k
# IFJlc2VhcmNoIEluc3RpdHV0aW9ucyBDQTEuMCwGA1UEAwwlSEFSSUNBIFRpbWUt
# c3RhbXBpbmcgQ2VydGlmaWNhdGVzIFJTQQIQf6d9Mni88oWq5vKGUOyscjALBglg
# hkgBZQMEAgGgggFnMBoGCSqGSIb3DQEJAzENBgsqhkiG9w0BCRABBDAcBgkqhkiG
# 9w0BCQUxDxcNMjcwMTAxMDcyMDM5WjArBgkqhkiG9w0BCTQxHjAcMAsGCWCGSAFl
# AwQCAaENBgkqhkiG9w0BAQsFADAvBgkqhkiG9w0BCQQxIgQguD5o+lDdKGEAjlOu
# akwqwdhX2ce/Bq96OMJA3qadWUAwgcwGCyqGSIb3DQEJEAIvMYG8MIG5MIG2MIGz
# BCCRmlKc9k4eJeuLQObi9rTLstTIols/UiMtFpJoZ4nhkzCBjjB6pHgwdjELMAkG
# A1UEBhMCR1IxNzA1BgNVBAoMLkhlbGxlbmljIEFjYWRlbWljIGFuZCBSZXNlYXJj
# aCBJbnN0aXR1dGlvbnMgQ0ExLjAsBgNVBAMMJUhBUklDQSBUaW1lLXN0YW1waW5n
# IENlcnRpZmljYXRlcyBSU0ECEH+nfTJ4vPKFqubyhlDsrHIwDQYJKoZIhvcNAQEL
# BQAEggGAq+O5xk0XSP2BH5xFmoNN7qYmEXSBE7cgoVcL1cUSIn6h6IttMF7lZgJ7
# KeqHklAsMX+fECz9QMUSNr97HYMu9rXWmDcOGtv+JdYTouGiY2HP2er1r+CZ21y4
# 4/0OTs/ncSVa4chvmdKOr+uvQEgG84Nqd7iysSl+CxeQVLy3Gfj3rGADU0RY3rmC
# c86Rt9VqoedSmrKdQHCYyU3L5bdCFKVQr4FcHV8QZ/G8uAPwJVmssGTDfyTsdy28
# xe9heG4B5GTAQBWYEOayNpcr9dDowtNln43y8QmNBo6d0eyEZuR/CEqFxwNZnYd0
# xw+EW4/YY1kW08j/asdcdrJ5tlSrTAOmTIHUNvnvR6yVU9PyCgWcspjUl46SpO6j
# CFIL5iT/Wq8MJyrAIV3c+7xkt/s0PGo3j380KMWu/5wXJUYQAiu77pLZRSRoV9ub
# tDv4l+Vvus/04iGYtz4cTAQB7EPIbDVRVIBRxqx6IYeQ+8S2wwLicpffeYbNtVez
# vOMK8gg6
# SIG # End signature block
