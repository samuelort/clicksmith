using Microsoft.Win32;

namespace Clicksmith.Core;

/// <summary>Machine policy is read independently by the settings app and engine at startup.</summary>
public sealed record ManagedPolicy(bool IsManaged = false, bool AllowText = false,
    bool AllowOpenApp = false, bool AllowPrimaryButtons = false)
{
    public static ManagedPolicy Current { get; } = Read();

    public bool PermitsPrimaryButtons => !IsManaged || AllowPrimaryButtons;

    public bool Allows(ActionKind kind) => !IsManaged || kind switch
    {
        ActionKind.TypeText => AllowText,
        ActionKind.OpenApp => AllowOpenApp,
        _ => true
    };

    private static ManagedPolicy Read()
    {
        if (!OperatingSystem.IsWindows()) return new();
        var managed = File.Exists(Path.Combine(AppContext.BaseDirectory, "managed-install"));
        try
        {
            using var machine = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64);
            using var key = machine.OpenSubKey(@"SOFTWARE\Policies\Clicksmith");
            if (!managed && key?.GetValue("Managed") is not 1) return new();
            return new(true, key?.GetValue("AllowText") is 1, key?.GetValue("AllowOpenApp") is 1,
                key?.GetValue("AllowPrimaryButtons") is 1);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            return new(managed);
        }
    }
}
