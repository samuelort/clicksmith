using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;
using Clicksmith.Core;

namespace Clicksmith.Engine;

/// <summary>Sends actions on its own thread so the mouse hook always returns immediately.</summary>
internal sealed class ActionSender : IDisposable
{
    private static readonly HashSet<string> CredentialProcesses = new(StringComparer.OrdinalIgnoreCase)
        { "consent.exe", "logonui.exe", "credentialuibroker.exe", "lockapp.exe" };

    private readonly BlockingCollection<(ButtonAction Action, RouterSnapshot Context)> _queue = new(64);
    private readonly Thread _thread;
    private Task<FocusCheck>? _focusCheck;
    private int _dropped;
    public Func<RouterSnapshot>? CurrentSnapshot { get; set; }
    private readonly string[] _allowedRoots = AppLocationPolicy.DefaultRoots();

    /// <summary>Called (on the action thread) when an action is deliberately not run.</summary>
    public Action<string>? Skipped { get; set; }

    private void Skip(string userMessage, string log)
    {
        Log.Write(log);
        Skipped?.Invoke(userMessage);
    }

    public ActionSender()
    {
        _thread = new Thread(Run) { IsBackground = true, Name = "Clicksmith actions" };
        _thread.Start();
    }

    /// <summary>Non-blocking. The worker reports overflow without holding up the mouse hook.</summary>
    public void Enqueue(ButtonAction action, RouterSnapshot context)
    {
        if (!_queue.TryAdd((action, context))) Interlocked.Exchange(ref _dropped, 1);
    }

    private void Run()
    {
        foreach (var (action, context) in _queue.GetConsumingEnumerable())
        {
            if (Interlocked.Exchange(ref _dropped, 0) != 0)
                Skip("Some button actions were skipped because the engine was busy.", "Action queue was full");
            try { Perform(action, context); }
            catch (Exception e) { Skip("A button action couldn't run. See Diagnostics.", "Action failed: " + e.GetType().Name); }
        }
    }

    private bool CanRun(RouterSnapshot context)
    {
        var current = CurrentSnapshot?.Invoke();
        if (current is not null && context.CanRun(current, Native.GetForegroundWindow(), Environment.TickCount64))
            return true;
        Skip("A button action was skipped because the active window or mapping changed.", "Action context changed");
        return false;
    }

    private void Perform(ButtonAction a, RouterSnapshot context)
    {
        if (!CanRun(context)) return;
        switch (a.Kind)
        {
            case ActionKind.Shortcut when a.Shortcut is { } s:
                SendShortcut(s);
                break;
            case ActionKind.MediaKey when a.Media is { } m:
                SendKeys(new List<Native.INPUT> { Key(MediaKeys.VirtualKey(m), false), Key(MediaKeys.VirtualKey(m), true) });
                break;
            case ActionKind.OpenApp when a.AppPath is { } path:
                if (!AppLocationPolicy.IsAllowed(path, _allowedRoots) || !File.Exists(path))
                {
                    Skip("App wasn't opened: only programs installed in approved locations can be opened.",
                        "Open app refused: not an installed program in a trusted folder");
                    return;
                }
                if (CanRun(context)) Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose();
                break;
            case ActionKind.TypeText when a.Text is { } text:
                if (context.App is null || CredentialProcesses.Contains(context.App))
                {
                    Skip("Text wasn't typed: the active app couldn't be verified as safe.", "Type text skipped: foreground app");
                    return;
                }
                Native.GetWindowThreadProcessId(context.Window, out var pid);
                switch (CheckFocus(pid))
                {
                    case FocusCheck.Password:
                        Skip("Text wasn't typed: a password field had focus.", "Type text skipped: password field");
                        return;
                    case FocusCheck.Unknown:
                        Skip("Text wasn't typed: the focused field couldn't be verified.", "Type text skipped: unknown focus");
                        return;
                }
                if (CanRun(context)) TypeText(text);
                break;
        }
    }

    private enum FocusCheck { Safe, Password, Unknown }

    private FocusCheck CheckFocus(uint pid)
    {
        // UI Automation providers can block beyond our timeout. Keep at most one call in flight.
        if (pid == 0 || _focusCheck is { IsCompleted: false }) return FocusCheck.Unknown;
        _focusCheck = Task.Run(() =>
        {
            try
            {
                var before = AutomationElement.FocusedElement;
                if (before is null || before.Current.ProcessId != pid) return FocusCheck.Unknown;
                if (before.GetCurrentPropertyValue(AutomationElement.IsPasswordProperty, ignoreDefaultValue: true) is not bool password)
                    return FocusCheck.Unknown;
                if (password) return FocusCheck.Password;
                var after = AutomationElement.FocusedElement;
                if (after is null || after.Current.ProcessId != pid ||
                    !before.GetRuntimeId().SequenceEqual(after.GetRuntimeId())) return FocusCheck.Unknown;
                return after.GetCurrentPropertyValue(AutomationElement.IsPasswordProperty, ignoreDefaultValue: true) switch
                {
                    true => FocusCheck.Password,
                    false => FocusCheck.Safe,
                    _ => FocusCheck.Unknown
                };
            }
            catch { return FocusCheck.Unknown; }
        });
        return _focusCheck.Wait(750) ? _focusCheck.Result : FocusCheck.Unknown;
    }

    private void SendShortcut(KeyShortcut s)
    {
        var mods = new List<ushort>();
        if (s.Ctrl) mods.Add(0x11);
        if (s.Alt) mods.Add(0x12);
        if (s.Shift) mods.Add(0x10);
        if (s.Win) mods.Add(0x5B);
        var inputs = new List<Native.INPUT>();
        foreach (var m in mods) inputs.Add(Key(m, false));
        inputs.Add(Key(s.Vk, false));
        inputs.Add(Key(s.Vk, true));
        for (var i = mods.Count - 1; i >= 0; i--) inputs.Add(Key(mods[i], true));
        SendKeys(inputs);
    }

    private void TypeText(string text)
    {
        var inputs = new List<Native.INPUT>();
        foreach (var c in text)
        {
            if (c == '\n') { inputs.Add(Key(0x0D, false)); inputs.Add(Key(0x0D, true)); continue; }
            if (c == '\t') { inputs.Add(Key(0x09, false)); inputs.Add(Key(0x09, true)); continue; }
            inputs.Add(Unicode(c, false));
            inputs.Add(Unicode(c, true));
        }
        SendKeys(inputs);
    }

    private static Native.INPUT Key(ushort vk, bool up)
    {
        var flags = up ? Native.KEYEVENTF_KEYUP : 0u;
        if (KeyNames.IsExtended(vk)) flags |= Native.KEYEVENTF_EXTENDEDKEY;
        return new Native.INPUT
        {
            type = Native.INPUT_KEYBOARD,
            u = new Native.InputUnion { ki = new Native.KEYBDINPUT { wVk = vk, dwFlags = flags, dwExtraInfo = (IntPtr)ClicksmithInfo.InjectedMarker } }
        };
    }

    private static Native.INPUT Unicode(char c, bool up) => new()
    {
        type = Native.INPUT_KEYBOARD,
        u = new Native.InputUnion
        {
            ki = new Native.KEYBDINPUT
            {
                wScan = c,
                dwFlags = Native.KEYEVENTF_UNICODE | (up ? Native.KEYEVENTF_KEYUP : 0u),
                dwExtraInfo = (IntPtr)ClicksmithInfo.InjectedMarker
            }
        }
    };

    private void SendKeys(List<Native.INPUT> inputs)
    {
        if (inputs.Count == 0) return;
        var arr = inputs.ToArray();
        var sent = Native.SendInput((uint)arr.Length, arr, Marshal.SizeOf<Native.INPUT>());
        if (sent != arr.Length) Skip("Windows rejected some or all of the input. The app may be running as administrator.", "SendInput did not accept all events");
    }

    public void Dispose()
    {
        _queue.CompleteAdding();
        _thread.Join(500);
    }
}
