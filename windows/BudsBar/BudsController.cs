using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Rfcomm;
using Windows.Devices.Enumeration;
using Windows.Networking.Sockets;
using Windows.Storage.Streams;

namespace BudsBar;

public enum LinkState
{
    Searching,
    Connecting,
    Connected
}

public readonly record struct BatteryInfo(int Level, bool Charging);

public sealed class BudsController : IDisposable
{
    private static readonly Guid[] HeyMelodyServiceUuids =
    {
        Guid.Parse("0000079a-d102-11e1-9b23-00025b00a5a5"),
        Guid.Parse("00001107-d102-11e1-9b23-00025b00a5a5")
    };

    private static readonly string[] BrandKeywords = { "oneplus", "oppo", "enco", "realme", "dizo" };

    private readonly FrameParser _parser = new();
    private readonly SemaphoreSlim _sendLock = new(1, 1);
    private CancellationTokenSource? _cts;
    private RfcommDeviceService? _service;
    private StreamSocket? _socket;
    private DataWriter? _writer;
    private byte _seq;
    private System.Threading.Timer? _pollTimer;
    private System.Threading.Timer? _reconnectTimer;
    private System.Threading.Timer? _inCaseDebounceTimer;
    private bool _disposed;

    public LinkState Link { get; private set; } = LinkState.Searching;
    public string DeviceName { get; private set; } = "Earbuds";
    public string? ProductId { get; private set; }
    public NoiseMode? Mode { get; private set; }
    public AncLevel? Level { get; private set; }
    public BatteryInfo? Left { get; private set; }
    public BatteryInfo? Right { get; private set; }
    public BatteryInfo? CaseBattery { get; private set; }
    public BatteryInfo? CachedLeftBattery { get; private set; }
    public BatteryInfo? CachedRightBattery { get; private set; }
    public bool? GameMode { get; private set; }
    public byte? EqId { get; private set; }
    public bool FindingBuds { get; private set; }
    public EarbudPresenceSnapshot Presence { get; private set; } = EarbudPresenceSnapshot.Disconnected;
    public DeviceProfileInfo Profile => DeviceProfileInfo.ForProductId(ProductId);

    public int? BudsBattery
    {
        get
        {
            if (Presence.Overall == OverallEarbudsState.BothInCase) return null;
            var levels = new List<int>();
            if (Presence.Left != EarbudPresenceState.InCase && Left is { } l) levels.Add(l.Level);
            if (Presence.Right != EarbudPresenceState.InCase && Right is { } r) levels.Add(r.Level);
            return levels.Count > 0 ? levels.Min() : null;
        }
    }

    public event Action? StateChanged;
    public event Action<string>? LogMessage;

    public void Start()
    {
        _ = ConnectAsync();
        _pollTimer = new System.Threading.Timer(_ => _ = RefreshAsync(), null, TimeSpan.FromSeconds(30), TimeSpan.FromSeconds(30));
        _reconnectTimer = new System.Threading.Timer(_ =>
        {
            if (Link == LinkState.Searching) _ = ConnectAsync();
        }, null, TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(5));
    }

    public void Reconnect()
    {
        DisconnectInternal();
        _ = ConnectAsync();
    }

    public async Task RefreshAsync()
    {
        if (Link != LinkState.Connected || Presence.Overall == OverallEarbudsState.BothInCase) return;
        await SendAsync(Command.Battery);
        await SendAsync(Command.NoiseQuery, new byte[] { 0x01, 0x01 });
    }

    public async Task SetModeAsync(NoiseMode mode, AncLevel? level = null)
    {
        if (Link != LinkState.Connected || Presence.Overall == OverallEarbudsState.BothInCase) return;
        if (mode == NoiseMode.Anc && level == null && Profile.Levels.Count > 0)
            level = Level ?? Profile.Levels[0];

        int modeType = mode switch
        {
            NoiseMode.Off => 1,
            NoiseMode.Transparency => 2,
            NoiseMode.Anc => level.HasValue ? (int)level.Value : 5,
            _ => 1
        };

        var bit = Profile.BitForModeType(modeType);
        if (bit == null) return;

        Mode = mode;
        Level = mode == NoiseMode.Anc ? level : null;
        NotifyChanged();

        int mask = 1 << bit.Value;
        var payload = new List<byte> { 0x01, 0x01 };
        for (int i = 0; i <= bit.Value / 8; i++)
            payload.Add((byte)((mask >> (8 * i)) & 0xFF));

        await SendAsync(Command.SetNoise, payload.ToArray());
    }

    public async Task SetGameModeAsync(bool on)
    {
        if (Link != LinkState.Connected || Presence.Overall == OverallEarbudsState.BothInCase) return;
        GameMode = on;
        NotifyChanged();
        await SendAsync(Command.SetSwitch, new byte[] { 0x06, (byte)(on ? 1 : 0) });
    }

    public async Task SetEqAsync(byte id)
    {
        if (Link != LinkState.Connected || Presence.Overall == OverallEarbudsState.BothInCase) return;
        EqId = id;
        NotifyChanged();
        await SendAsync(Command.SetEq, new[] { id });
    }

    public async Task FindBudsAsync(bool start)
    {
        if (Link != LinkState.Connected) return;
        if (start && Presence.Overall == OverallEarbudsState.BothInCase) return;
        FindingBuds = start;
        NotifyChanged();
        await SendAsync(Command.FindBuds, new byte[] { (byte)(start ? 1 : 0) });
    }

    private async Task ConnectAsync()
    {
        if (_disposed || Link != LinkState.Searching) return;
        Link = LinkState.Connecting;
        NotifyChanged();

        try
        {
            var service = await FindTargetServiceAsync();
            if (service == null)
            {
                Link = LinkState.Searching;
                NotifyChanged();
                return;
            }

            _service = service;
            DeviceName = string.IsNullOrWhiteSpace(service.Device?.Name) ? "Earbuds" : service.Device.Name;

            var socket = new StreamSocket();
            await socket.ConnectAsync(service.ConnectionHostName, service.ConnectionServiceName);

            _socket = socket;
            _writer = new DataWriter(socket.OutputStream);
            _cts = new CancellationTokenSource();

            Link = LinkState.Connected;
            Presence = new EarbudPresenceSnapshot(EarbudPresenceState.Unknown, EarbudPresenceState.Unknown, ChargingCaseState.Unknown, OverallEarbudsState.Unknown);
            NotifyChanged();
            LogMessage?.Invoke($"Connected to {DeviceName}");

            _ = ReadLoopAsync(socket, _cts.Token);

            await SendAsync(Command.Hello);
            await SendAsync(Command.ProductId);
            await SendAsync(Command.Subscribe, new byte[] { 0x03, 0x01, 0x02, 0x03 });
            await SendAsync(Command.WearStatus);
            await SendAsync(Command.EqQuery);
            await SendAsync(Command.SwitchQuery, new byte[] { 0x01, 0x06 });
            await RefreshAsync();
        }
        catch (Exception ex)
        {
            LogMessage?.Invoke($"Connect failed: {ex.Message}");
            DisconnectInternal();
        }
    }

    private static async Task<RfcommDeviceService?> FindTargetServiceAsync()
    {
        foreach (var uuid in HeyMelodyServiceUuids)
        {
            var selector = RfcommDeviceService.GetDeviceSelector(RfcommServiceId.FromUuid(uuid));
            var infos = await DeviceInformation.FindAllAsync(selector);
            foreach (var info in infos)
            {
                var svc = await RfcommDeviceService.FromIdAsync(info.Id);
                if (svc?.Device?.ConnectionStatus == BluetoothConnectionStatus.Connected)
                    return svc;
                svc?.Dispose();
            }
        }

        var sppSelector = RfcommDeviceService.GetDeviceSelector(RfcommServiceId.SerialPort);
        var sppInfos = await DeviceInformation.FindAllAsync(sppSelector);
        foreach (var info in sppInfos)
        {
            var svc = await RfcommDeviceService.FromIdAsync(info.Id);
            var name = svc?.Device?.Name?.ToLowerInvariant() ?? "";
            if (svc?.Device?.ConnectionStatus == BluetoothConnectionStatus.Connected &&
                BrandKeywords.Any(k => name.Contains(k)))
                return svc;
            svc?.Dispose();
        }

        return null;
    }

    private async Task ReadLoopAsync(StreamSocket socket, CancellationToken ct)
    {
        using var reader = new DataReader(socket.InputStream) { InputStreamOptions = InputStreamOptions.Partial };
        try
        {
            while (!ct.IsCancellationRequested)
            {
                uint count = await reader.LoadAsync(1024).AsTask(ct);
                if (count == 0) break;
                var bytes = new byte[count];
                reader.ReadBytes(bytes);
                foreach (var frame in _parser.Feed(bytes))
                    HandleFrame(frame);
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            LogMessage?.Invoke($"RFCOMM read ended: {ex.Message}");
        }
        finally
        {
            DisconnectInternal();
        }
    }

    private async Task SendAsync(ushort cmd, byte[]? payload = null)
    {
        if (_writer == null || Link != LinkState.Connected) return;
        await _sendLock.WaitAsync();
        try
        {
            if (_writer == null) return;
            _seq++;
            var data = new Frame(cmd, _seq, payload ?? Array.Empty<byte>()).Encode();
            _writer.WriteBytes(data);
            await _writer.StoreAsync();
        }
        catch (Exception ex)
        {
            LogMessage?.Invoke($"Send failed: {ex.Message}");
            DisconnectInternal();
        }
        finally
        {
            _sendLock.Release();
        }
    }

    private void HandleFrame(Frame frame)
    {
        var p = frame.Payload;
        switch (frame.CommandId)
        {
            case Command.ProductId | 0x8000:
                if (p.Length >= 4 && p[0] == 0)
                {
                    ProductId = $"{p[3]:X2}{p[2]:X2}{p[1]:X2}";
                    NotifyChanged();
                }
                break;

            case Command.Battery | 0x8000:
                ParseBattery(p);
                break;

            case Command.NoiseQuery | 0x8000:
                ParseNoise(p);
                break;

            case Command.SetNoise | 0x8000:
                _ = SendAsync(Command.NoiseQuery, new byte[] { 0x01, 0x01 });
                break;

            case Command.SwitchQuery | 0x8000:
                if (p.Length >= 2 && p[0] == 0)
                {
                    for (int i = 2, n = 0; n < p[1] && i + 1 < p.Length; n++, i += 2)
                        if (p[i] == 0x06) GameMode = p[i + 1] == 1;
                    NotifyChanged();
                }
                break;

            case Command.EqQuery | 0x8000:
                if (p.Length >= 2 && p[0] == 0)
                {
                    EqId = p[1];
                    NotifyChanged();
                }
                break;

            case Command.EqPush:
                if (p.Length >= 1)
                {
                    EqId = p[0];
                    NotifyChanged();
                }
                break;

            case Command.WearStatus | 0x8000:
                ParseWear(p);
                break;

            case Command.StatusPush:
                if (p.Length >= 1)
                {
                    switch (p[0])
                    {
                        case 0x01: ParseBattery(p); break;
                        case 0x02: ParseWear(p); break;
                        case 0x03: ParseNoise(p); break;
                        case 0x05 when p.Length >= 2: GameMode = p[1] != 0; NotifyChanged(); break;
                    }
                }
                break;
        }
    }

    private void ParseBattery(byte[] p)
    {
        if (p.Length < 2) return;
        int count = p[1];
        var seen = new HashSet<byte>();
        for (int i = 2, n = 0; n < count && i + 1 < p.Length; n++, i += 2)
        {
            byte id = p[i];
            seen.Add(id);
            var info = new BatteryInfo(p[i + 1] & 0x7F, (p[i + 1] & 0x80) != 0);
            switch (id)
            {
                case 1:
                    Left = info;
                    CachedLeftBattery = info;
                    break;
                case 2:
                    Right = info;
                    CachedRightBattery = info;
                    break;
                case 3:
                    CaseBattery = (info.Level > 0 || info.Charging) ? info : null;
                    break;
            }
        }
        if (!seen.Contains(1)) Left = null;
        if (!seen.Contains(2)) Right = null;
        if (!seen.Contains(3)) CaseBattery = null;
        NotifyChanged();
    }

    private void ParseNoise(byte[] p)
    {
        if (p.Length < 3) return;
        for (int idx = 0; idx < p.Length - 2; idx++)
        {
            if (p[idx] != 0x01 || p[idx + 1] != 0x01) continue;
            int mask = p[idx + 2] | (idx + 3 < p.Length ? (p[idx + 3] << 8) : 0);
            if (mask == 0) continue;

            int bit = 0;
            while ((mask & (1 << bit)) == 0) bit++;
            if (!Profile.ReportedBits.TryGetValue(bit, out int modeType)) return;

            Mode = modeType switch
            {
                1 => NoiseMode.Off,
                2 or 6 => NoiseMode.Transparency,
                _ => NoiseMode.Anc
            };
            Level = Enum.IsDefined(typeof(AncLevel), modeType) ? (AncLevel)modeType : (Mode == NoiseMode.Anc ? Level : null);
            NotifyChanged();
            return;
        }
    }

    private void ParseWear(byte[] p)
    {
        var decoded = HeyMelodyPresenceDecoder.DecodeWearPayload(p);
        if (decoded == null) return;

        var targetLeft = decoded.Value.Left ?? Presence.Left;
        var targetRight = decoded.Value.Right ?? Presence.Right;
        var targetCase = decoded.Value.Case ?? Presence.ChargingCase;

        if (targetLeft == EarbudPresenceState.InCase || targetRight == EarbudPresenceState.InCase)
        {
            _inCaseDebounceTimer?.Dispose();
            _inCaseDebounceTimer = new System.Threading.Timer(_ => ApplyPresence(targetLeft, targetRight, targetCase), null, 350, Timeout.Infinite);
        }
        else
        {
            _inCaseDebounceTimer?.Dispose();
            ApplyPresence(targetLeft, targetRight, targetCase);
        }
    }

    private void ApplyPresence(EarbudPresenceState left, EarbudPresenceState right, ChargingCaseState chargingCase)
    {
        var prev = Presence;
        var next = new EarbudPresenceSnapshot(left, right, chargingCase, HeyMelodyPresenceDecoder.ComputeOverall(left, right));
        if (next == prev) return;

        Presence = next;
        NotifyChanged();

        if (next.Overall == OverallEarbudsState.BothInCase)
        {
            if (FindingBuds) _ = FindBudsAsync(false);
        }
        else if (prev.Overall == OverallEarbudsState.BothInCase ||
                 (prev.Left == EarbudPresenceState.InCase && next.Left == EarbudPresenceState.OutOfCase) ||
                 (prev.Right == EarbudPresenceState.InCase && next.Right == EarbudPresenceState.OutOfCase))
        {
            _ = RefreshAsync();
        }
    }

    private void DisconnectInternal()
    {
        _inCaseDebounceTimer?.Dispose();
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;

        try { _writer?.Dispose(); } catch { }
        try { _socket?.Dispose(); } catch { }
        try { _service?.Dispose(); } catch { }

        _writer = null;
        _socket = null;
        _service = null;

        Left = null;
        Right = null;
        CaseBattery = null;
        Presence = EarbudPresenceSnapshot.Disconnected;
        Link = LinkState.Searching;
        NotifyChanged();
    }

    private void NotifyChanged() => StateChanged?.Invoke();

    public void Dispose()
    {
        _disposed = true;
        _pollTimer?.Dispose();
        _reconnectTimer?.Dispose();
        DisconnectInternal();
        _sendLock.Dispose();
    }
}
