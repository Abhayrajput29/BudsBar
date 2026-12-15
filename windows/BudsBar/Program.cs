using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace BudsBar;

internal static class Program
{
    [DllImport("kernel32.dll")]
    private static extern bool AttachConsole(int dwProcessId);

    [STAThread]
    static void Main(string[] args)
    {
        int cliIndex = Array.IndexOf(args, "--cli");
        if (cliIndex >= 0)
        {
            AttachConsole(-1);
            string action = cliIndex + 1 < args.Length ? args[cliIndex + 1] : "status";
            RunCliAsync(action).GetAwaiter().GetResult();
            return;
        }

        using var mutex = new Mutex(true, @"Global\BudsBar_SingleInstance", out bool isNew);
        if (!isNew) return;

        ApplicationConfiguration.Initialize();
        Application.Run(new BudsBarTrayContext());
    }

    private static async Task RunCliAsync(string action)
    {
        using var buds = new BudsController();
        buds.Start();

        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (buds.Link != LinkState.Connected && DateTime.UtcNow < deadline)
            await Task.Delay(150);

        if (buds.Link == LinkState.Connected)
        {
            await Task.Delay(600);
            switch (action.ToLowerInvariant())
            {
                case "anc": await buds.SetModeAsync(NoiseMode.Anc); break;
                case "transparency": await buds.SetModeAsync(NoiseMode.Transparency); break;
                case "off": await buds.SetModeAsync(NoiseMode.Off); break;
                case "smart": await buds.SetModeAsync(NoiseMode.Anc, AncLevel.Smart); break;
                case "max": await buds.SetModeAsync(NoiseMode.Anc, AncLevel.Max); break;
                case "moderate": await buds.SetModeAsync(NoiseMode.Anc, AncLevel.Moderate); break;
                case "mild": await buds.SetModeAsync(NoiseMode.Anc, AncLevel.Mild); break;
                case "adaptive": await buds.SetModeAsync(NoiseMode.Anc, AncLevel.Adaptive); break;
                case "lowlatency=on": await buds.SetGameModeAsync(true); break;
                case "lowlatency=off": await buds.SetGameModeAsync(false); break;
                case "find=on": await buds.FindBudsAsync(true); break;
                case "find=off": await buds.FindBudsAsync(false); break;
            }
            await Task.Delay(400);
        }

        Console.WriteLine($"device:   {buds.DeviceName} [{buds.ProductId ?? "?"}] {buds.Link}");
        Console.WriteLine($"presence: {buds.Presence.Overall} (L={buds.Presence.Left}, R={buds.Presence.Right}, Case={buds.Presence.ChargingCase})");
        Console.WriteLine($"mode:     {buds.Mode?.ToString() ?? "unknown"} {(buds.Level.HasValue ? $"({buds.Level})" : "")}");
        Console.WriteLine($"battery:  L={buds.Left?.Level.ToString() ?? "—"}% R={buds.Right?.Level.ToString() ?? "—"}% Case={buds.CaseBattery?.Level.ToString() ?? "—"}%");
        Environment.Exit(buds.Link == LinkState.Connected ? 0 : 1);
    }
}

internal sealed class BudsBarTrayContext : ApplicationContext
{
    private readonly BudsController _buds = new();
    private readonly NotifyIcon _trayIcon;
    private readonly FlyoutForm _flyout;
    private Icon? _currentIcon;

    public BudsBarTrayContext()
    {
        _flyout = new FlyoutForm(_buds);

        var menu = new ContextMenuStrip();
        menu.Items.Add("Open BudsBar", null, (_, _) => _flyout.ShowNearTray());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Noise Cancellation", null, (_, _) => _ = _buds.SetModeAsync(NoiseMode.Anc));
        menu.Items.Add("Transparency", null, (_, _) => _ = _buds.SetModeAsync(NoiseMode.Transparency));
        menu.Items.Add("Off", null, (_, _) => _ = _buds.SetModeAsync(NoiseMode.Off));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Reconnect", null, (_, _) => _buds.Reconnect());
        menu.Items.Add("Quit", null, (_, _) => ExitThread());

        _trayIcon = new NotifyIcon
        {
            Visible = true,
            ContextMenuStrip = menu
        };
        _trayIcon.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left)
            {
                if (_flyout.Visible) _flyout.Hide();
                else _flyout.ShowNearTray();
            }
        };

        _buds.StateChanged += () =>
        {
            if (_flyout.IsHandleCreated && !_flyout.IsDisposed)
                _flyout.BeginInvoke(UpdateTrayIcon);
        };

        UpdateTrayIcon();
        _buds.Start();
    }

    private void UpdateTrayIcon()
    {
        bool connected = _buds.Link == LinkState.Connected;
        bool charging = (_buds.Presence.Left != EarbudPresenceState.InCase && _buds.Left?.Charging == true)
                     || (_buds.Presence.Right != EarbudPresenceState.InCase && _buds.Right?.Charging == true);
        var next = TrayIconRenderer.Render(_buds.BudsBattery, connected, charging);
        _trayIcon.Icon = next;
        _currentIcon?.Dispose();
        _currentIcon = next;

        string status = connected
            ? (_buds.Presence.Overall == OverallEarbudsState.BothInCase
                ? "In case"
                : (_buds.BudsBattery is int pct ? $"{pct}%" : "Connected"))
            : "Not connected";
        _trayIcon.Text = $"BudsBar — {status}";
    }

    protected override void ExitThreadCore()
    {
        _trayIcon.Visible = false;
        _trayIcon.Dispose();
        _currentIcon?.Dispose();
        _flyout.Dispose();
        _buds.Dispose();
        base.ExitThreadCore();
    }
}
