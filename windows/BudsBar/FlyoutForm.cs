using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

namespace BudsBar;

public static class TrayIconRenderer
{
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    public static Icon Render(int? level, bool connected, bool charging)
    {
        using var bmp = new Bitmap(32, 32);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.Clear(Color.Transparent);

        var trackColor = Color.FromArgb(90, 200, 200, 210);
        var ringColor = !connected || level == null
            ? Color.FromArgb(110, 160, 160, 170)
            : charging
                ? Color.FromArgb(48, 209, 88)
                : level <= 20
                    ? Color.FromArgb(255, 69, 58)
                    : Color.FromArgb(10, 132, 255);

        using (var trackPen = new Pen(trackColor, 2.8f))
            g.DrawEllipse(trackPen, 3, 3, 26, 26);

        if (connected && level is int pct && pct > 0)
        {
            using var ringPen = new Pen(ringColor, 2.8f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            float sweep = Math.Clamp(pct, 0, 100) * 3.6f;
            g.DrawArc(ringPen, 3, 3, 26, 26, -90, sweep);
        }

        // Two minimal earbud silhouettes inside the ring
        var budColor = connected ? Color.White : Color.FromArgb(150, 210, 210, 220);
        using var budBrush = new SolidBrush(budColor);
        g.FillEllipse(budBrush, 9, 10, 6, 6);
        g.FillRectangle(budBrush, 11, 15, 2.5f, 7);
        g.FillEllipse(budBrush, 17, 10, 6, 6);
        g.FillRectangle(budBrush, 18.5f, 15, 2.5f, 7);

        IntPtr hIcon = bmp.GetHicon();
        try
        {
            return (Icon)Icon.FromHandle(hIcon).Clone();
        }
        finally
        {
            DestroyIcon(hIcon);
        }
    }
}

public sealed class FlyoutForm : Form
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    private readonly BudsController _buds;
    private readonly Label _titleLabel = new();
    private readonly Label _subtitleLabel = new();
    private readonly Panel _modesPanel = new();
    private readonly Panel _levelsPanel = new();
    private readonly Label _inCaseBanner = new();
    private readonly Label _leftLabel = new();
    private readonly Label _rightLabel = new();
    private readonly Label _caseLabel = new();
    private readonly Panel _morePanel = new();
    private readonly Button _moreBtn = new();
    private readonly Button _reconnectBtn = new();
    private readonly CheckBox _startupCheck = new();
    private bool _moreExpanded;

    private static readonly Color BgColor = Color.FromArgb(28, 28, 32);
    private static readonly Color CardColor = Color.FromArgb(42, 42, 48);
    private static readonly Color AccentColor = Color.FromArgb(10, 132, 255);

    public FlyoutForm(BudsController buds)
    {
        _buds = buds;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        BackColor = BgColor;
        ForeColor = Color.White;
        Font = new Font("Segoe UI", 9.5f);
        Width = 300;
        Height = 250;
        Padding = new Padding(12);

        int cornerPref = 2; // DWMWCP_ROUND
        DwmSetWindowAttribute(Handle, 33, ref cornerPref, sizeof(int));

        BuildLayout();
        Deactivate += (_, _) => Hide();
        _buds.StateChanged += () =>
        {
            if (IsHandleCreated && !IsDisposed)
                BeginInvoke(RefreshUi);
        };
    }

    private void BuildLayout()
    {
        var root = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill,
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            AutoSize = true,
            BackColor = BgColor
        };

        // Header
        var header = new Panel { Width = 276, Height = 44 };
        _titleLabel.Font = new Font("Segoe UI Semibold", 10.5f);
        _titleLabel.ForeColor = Color.White;
        _titleLabel.Location = new Point(0, 0);
        _titleLabel.Width = 210;
        _titleLabel.AutoEllipsis = true;

        _subtitleLabel.Font = new Font("Segoe UI", 8.5f);
        _subtitleLabel.ForeColor = Color.FromArgb(175, 175, 185);
        _subtitleLabel.Location = new Point(0, 21);
        _subtitleLabel.Width = 210;
        _subtitleLabel.AutoEllipsis = true;

        _moreBtn.Text = "More";
        _moreBtn.FlatStyle = FlatStyle.Flat;
        _moreBtn.FlatAppearance.BorderSize = 0;
        _moreBtn.BackColor = CardColor;
        _moreBtn.ForeColor = Color.White;
        _moreBtn.Size = new Size(56, 26);
        _moreBtn.Location = new Point(220, 8);
        _moreBtn.Click += (_, _) => { _moreExpanded = !_moreExpanded; RefreshUi(); };

        header.Controls.AddRange(new Control[] { _titleLabel, _subtitleLabel, _moreBtn });
        root.Controls.Add(header);

        // In-case banner
        _inCaseBanner.Text = "Earbuds in charging case\nControls paused until removed";
        _inCaseBanner.BackColor = CardColor;
        _inCaseBanner.ForeColor = Color.FromArgb(210, 210, 220);
        _inCaseBanner.Padding = new Padding(10);
        _inCaseBanner.Size = new Size(276, 48);
        _inCaseBanner.Visible = false;
        root.Controls.Add(_inCaseBanner);

        // Modes row
        _modesPanel.Width = 276;
        _modesPanel.Height = 36;
        _modesPanel.Margin = new Padding(0, 6, 0, 4);
        root.Controls.Add(_modesPanel);

        // Levels row
        _levelsPanel.Width = 276;
        _levelsPanel.Height = 30;
        _levelsPanel.Margin = new Padding(0, 0, 0, 6);
        root.Controls.Add(_levelsPanel);

        // Battery row
        var battRow = new TableLayoutPanel
        {
            Width = 276,
            Height = 28,
            ColumnCount = 3,
            BackColor = CardColor,
            Padding = new Padding(6, 4, 6, 4)
        };
        battRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.3f));
        battRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.3f));
        battRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.3f));
        foreach (var lbl in new[] { _leftLabel, _rightLabel, _caseLabel })
        {
            lbl.Dock = DockStyle.Fill;
            lbl.TextAlign = ContentAlignment.MiddleCenter;
            lbl.Font = new Font("Segoe UI", 8.5f);
            lbl.ForeColor = Color.White;
        }
        battRow.Controls.Add(_leftLabel, 0, 0);
        battRow.Controls.Add(_rightLabel, 1, 0);
        battRow.Controls.Add(_caseLabel, 2, 0);
        root.Controls.Add(battRow);

        // More panel
        _morePanel.Width = 276;
        _morePanel.AutoSize = true;
        _morePanel.Margin = new Padding(0, 6, 0, 4);
        _morePanel.Visible = false;
        root.Controls.Add(_morePanel);

        // Footer
        var footer = new Panel { Width = 276, Height = 34, Margin = new Padding(0, 8, 0, 0) };
        _startupCheck.Text = "Start with Windows";
        _startupCheck.ForeColor = Color.FromArgb(190, 190, 200);
        _startupCheck.Font = new Font("Segoe UI", 8.5f);
        _startupCheck.AutoSize = true;
        _startupCheck.Location = new Point(0, 7);
        _startupCheck.Checked = IsStartupEnabled();
        _startupCheck.CheckedChanged += (_, _) => SetStartupEnabled(_startupCheck.Checked);

        _reconnectBtn.Text = "Reconnect";
        _reconnectBtn.FlatStyle = FlatStyle.Flat;
        _reconnectBtn.FlatAppearance.BorderSize = 0;
        _reconnectBtn.BackColor = CardColor;
        _reconnectBtn.ForeColor = Color.White;
        _reconnectBtn.Size = new Size(78, 26);
        _reconnectBtn.Location = new Point(144, 4);
        _reconnectBtn.Click += (_, _) => _buds.Reconnect();

        var quitBtn = new Button
        {
            Text = "Quit",
            FlatStyle = FlatStyle.Flat,
            BackColor = CardColor,
            ForeColor = Color.FromArgb(255, 110, 100),
            Size = new Size(48, 26),
            Location = new Point(228, 4)
        };
        quitBtn.FlatAppearance.BorderSize = 0;
        quitBtn.Click += (_, _) => Application.Exit();

        footer.Controls.AddRange(new Control[] { _startupCheck, _reconnectBtn, quitBtn });
        root.Controls.Add(footer);

        Controls.Add(root);
        RefreshUi();
    }

    public void ShowNearTray()
    {
        RefreshUi();
        var workArea = Screen.PrimaryScreen?.WorkingArea ?? Screen.GetBounds(Cursor.Position);
        Location = new Point(workArea.Right - Width - 12, workArea.Bottom - Height - 12);
        Show();
        Activate();
    }

    private void RefreshUi()
    {
        _titleLabel.Text = _buds.DeviceName;
        _subtitleLabel.Text = _buds.Link switch
        {
            LinkState.Connected when _buds.Presence.Overall == OverallEarbudsState.BothInCase =>
                _buds.CaseBattery is { } c ? $"Case {c.Level}% · In case" : "In case",
            LinkState.Connected => FormatConnectedSubtitle(),
            LinkState.Connecting => "Connecting…",
            _ => "Not connected"
        };

        bool connected = _buds.Link == LinkState.Connected;
        bool bothInCase = connected && _buds.Presence.Overall == OverallEarbudsState.BothInCase;
        _inCaseBanner.Visible = bothInCase;
        _modesPanel.Visible = connected && !bothInCase;
        _levelsPanel.Visible = connected && !bothInCase && _buds.Mode == NoiseMode.Anc && _buds.Profile.Levels.Count > 0;
        _moreBtn.Visible = connected && !bothInCase;
        _morePanel.Visible = connected && !bothInCase && _moreExpanded;

        if (_modesPanel.Visible) RebuildModes();
        if (_levelsPanel.Visible) RebuildLevels();
        if (_morePanel.Visible) RebuildMore();

        _leftLabel.Text = FormatBudBattery("L", _buds.Left, _buds.Presence.Left);
        _rightLabel.Text = FormatBudBattery("R", _buds.Right, _buds.Presence.Right);
        _caseLabel.Text = _buds.CaseBattery is { } cb ? $"Case {cb.Level}%" : "Case —";

        Height = PreferredSize.Height + 6;
        var workArea = Screen.PrimaryScreen?.WorkingArea ?? Screen.GetBounds(Location);
        if (Visible) Location = new Point(workArea.Right - Width - 12, workArea.Bottom - Height - 12);
    }

    private string FormatConnectedSubtitle()
    {
        var modeText = _buds.Mode switch
        {
            NoiseMode.Off => "Off",
            NoiseMode.Transparency => "Transparency",
            NoiseMode.Anc => _buds.Level is { } lvl ? $"ANC · {lvl}" : "ANC",
            _ => "Connected"
        };
        if (_buds.Presence.Overall == OverallEarbudsState.LeftOnly) modeText = $"L only · {modeText}";
        if (_buds.Presence.Overall == OverallEarbudsState.RightOnly) modeText = $"R only · {modeText}";
        return _buds.BudsBattery is int pct ? $"{pct}% · {modeText}" : modeText;
    }

    private static string FormatBudBattery(string side, BatteryInfo? battery, EarbudPresenceState presence)
    {
        if (presence == EarbudPresenceState.InCase)
            return battery is { } b ? $"{side} {b.Level}%{(b.Charging ? " ⚡" : "")}" : $"{side} In case";
        return battery is { } live ? $"{side} {live.Level}%{(live.Charging ? " ⚡" : "")}" : $"{side} —";
    }

    private void RebuildModes()
    {
        _modesPanel.Controls.Clear();
        var items = new[] { (NoiseMode.Off, "Off"), (NoiseMode.Transparency, "Transparency"), (NoiseMode.Anc, "ANC") };
        int w = 88;
        for (int i = 0; i < items.Length; i++)
        {
            var (mode, title) = items[i];
            var btn = MakePillButton(title, _buds.Mode == mode, w, 30);
            btn.Location = new Point(i * 94, 2);
            btn.Click += (_, _) => _ = _buds.SetModeAsync(mode);
            _modesPanel.Controls.Add(btn);
        }
    }

    private void RebuildLevels()
    {
        _levelsPanel.Controls.Clear();
        var levels = _buds.Profile.Levels;
        if (levels.Count == 0) return;
        int w = (276 - (levels.Count - 1) * 4) / levels.Count;
        for (int i = 0; i < levels.Count; i++)
        {
            var lvl = levels[i];
            var btn = MakePillButton(lvl.ToString(), _buds.Level == lvl, w, 24);
            btn.Font = new Font("Segoe UI", 8f);
            btn.Location = new Point(i * (w + 4), 2);
            btn.Click += (_, _) => _ = _buds.SetModeAsync(NoiseMode.Anc, lvl);
            _levelsPanel.Controls.Add(btn);
        }
    }

    private void RebuildMore()
    {
        _morePanel.Controls.Clear();
        var stack = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoSize = true, Width = 276 };

        if (_buds.Profile.EqPresets.Count > 0)
        {
            var eqRow = new FlowLayoutPanel { Width = 276, Height = 30 };
            foreach (var (id, name) in _buds.Profile.EqPresets)
            {
                var btn = MakePillButton(name, _buds.EqId == id, 86, 24);
                btn.Click += (_, _) => _ = _buds.SetEqAsync(id);
                eqRow.Controls.Add(btn);
            }
            stack.Controls.Add(eqRow);
        }

        var lowLatBtn = MakePillButton($"Low latency: {(_buds.GameMode == true ? "On" : "Off")}", _buds.GameMode == true, 276, 28);
        lowLatBtn.Click += (_, _) => _ = _buds.SetGameModeAsync(!(_buds.GameMode ?? false));
        stack.Controls.Add(lowLatBtn);

        var findBtn = MakePillButton(_buds.FindingBuds ? "Stop Find Earbuds" : "Find Earbuds", _buds.FindingBuds, 276, 28);
        findBtn.Click += (_, _) => _ = _buds.FindBudsAsync(!_buds.FindingBuds);
        stack.Controls.Add(findBtn);

        _morePanel.Controls.Add(stack);
    }

    private static Button MakePillButton(string text, bool selected, int width, int height)
    {
        var btn = new Button
        {
            Text = text,
            Width = width,
            Height = height,
            FlatStyle = FlatStyle.Flat,
            BackColor = selected ? AccentColor : CardColor,
            ForeColor = Color.White,
            Font = new Font("Segoe UI Semibold", 8.5f)
        };
        btn.FlatAppearance.BorderSize = 0;
        return btn;
    }

    private static bool IsStartupEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", false);
        return key?.GetValue("BudsBar") != null;
    }

    private static void SetStartupEnabled(bool enabled)
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true);
        if (key == null) return;
        if (enabled && Environment.ProcessPath is { } exe)
            key.SetValue("BudsBar", $"\"{exe}\"");
        else
            key.DeleteValue("BudsBar", false);
    }
}
