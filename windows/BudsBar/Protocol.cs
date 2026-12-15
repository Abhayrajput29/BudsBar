using System;
using System.Collections.Generic;
using System.Linq;

namespace BudsBar;

public static class Command
{
    public const ushort Hello = 0x0100;
    public const ushort ProductId = 0x0103;
    public const ushort Battery = 0x0106;
    public const ushort GestureQuery = 0x0108;
    public const ushort WearStatus = 0x0109;
    public const ushort NoiseQuery = 0x010C;
    public const ushort SwitchQuery = 0x010D;
    public const ushort EqQuery = 0x010F;
    public const ushort EqListQuery = 0x0122;
    public const ushort StatusPush = 0x0204;
    public const ushort Subscribe = 0x0205;
    public const ushort FindBuds = 0x0400;
    public const ushort SetSwitch = 0x0403;
    public const ushort SetNoise = 0x0404;
    public const ushort SetEq = 0x0406;
    public const ushort EqPush = 0x0504;
}

public readonly record struct Frame(ushort CommandId, byte Seq, byte[] Payload)
{
    public byte[] Encode()
    {
        var bytes = new byte[9 + Payload.Length];
        bytes[0] = 0xAA;
        bytes[1] = (byte)((Payload.Length + 7) & 0xFF);
        bytes[2] = 0x00;
        bytes[3] = 0x00;
        bytes[4] = (byte)(CommandId & 0xFF);
        bytes[5] = (byte)(CommandId >> 8);
        bytes[6] = Seq;
        bytes[7] = (byte)(Payload.Length & 0xFF);
        bytes[8] = (byte)(Payload.Length >> 8);
        Buffer.BlockCopy(Payload, 0, bytes, 9, Payload.Length);
        return bytes;
    }
}

public sealed class FrameParser
{
    private readonly List<byte> _buffer = new();

    public List<Frame> Feed(ReadOnlySpan<byte> data)
    {
        foreach (var b in data) _buffer.Add(b);
        var frames = new List<Frame>();
        int i = 0;

        while (i < _buffer.Count)
        {
            if (_buffer[i] != 0xAA) { i++; continue; }

            int pos = i + 1;
            int totalLen = 0;
            int shift = 0;
            bool complete = false;

            while (pos < _buffer.Count)
            {
                byte b = _buffer[pos];
                totalLen |= (b & 0x7F) << shift;
                pos++;
                if ((b & 0x80) == 0) { complete = true; break; }
                shift += 7;
                if (shift > 21) break;
            }

            if (!complete) break;
            int frameEnd = pos + totalLen;
            if (frameEnd > _buffer.Count) break;

            int headerOffset = pos + 2;
            if (headerOffset + 5 <= frameEnd)
            {
                ushort cmd = (ushort)(_buffer[headerOffset] | (_buffer[headerOffset + 1] << 8));
                byte seq = _buffer[headerOffset + 2];
                int payloadLen = _buffer[headerOffset + 3] | (_buffer[headerOffset + 4] << 8);
                int payloadStart = headerOffset + 5;
                int actualLen = Math.Max(0, Math.Min(payloadLen, frameEnd - payloadStart));
                var payload = _buffer.GetRange(payloadStart, actualLen).ToArray();
                frames.Add(new Frame(cmd, seq, payload));
            }
            i = frameEnd;
        }

        if (i > 0) _buffer.RemoveRange(0, Math.Min(i, _buffer.Count));
        return frames;
    }
}

public enum NoiseMode
{
    Off,
    Transparency,
    Anc
}

public enum AncLevel
{
    Smart = 7,
    Max = 4,
    Moderate = 8,
    Mild = 3,
    Adaptive = 10
}

public enum EarbudPresenceState
{
    OutOfCase,
    InCase,
    Unknown,
    Disconnected
}

public enum ChargingCaseState
{
    Connected,
    Disconnected,
    Unknown
}

public enum OverallEarbudsState
{
    BothAvailable,
    LeftOnly,
    RightOnly,
    BothInCase,
    Unknown
}

public sealed record EarbudPresenceSnapshot(
    EarbudPresenceState Left,
    EarbudPresenceState Right,
    ChargingCaseState ChargingCase,
    OverallEarbudsState Overall)
{
    public bool HasActiveBud =>
        Overall != OverallEarbudsState.BothInCase &&
        (Left != EarbudPresenceState.Disconnected || Right != EarbudPresenceState.Disconnected);

    public static readonly EarbudPresenceSnapshot Disconnected =
        new(EarbudPresenceState.Disconnected, EarbudPresenceState.Disconnected, ChargingCaseState.Disconnected, OverallEarbudsState.Unknown);
}

public static class HeyMelodyPresenceDecoder
{
    public static (EarbudPresenceState? Left, EarbudPresenceState? Right, ChargingCaseState? Case)? DecodeWearPayload(byte[] payload)
    {
        if (payload.Length < 2) return null;
        int count = payload[1];
        int i = 2;
        EarbudPresenceState? left = null;
        EarbudPresenceState? right = null;
        ChargingCaseState? caseState = null;
        bool any = false;

        for (int n = 0; n < count && i + 1 < payload.Length; n++, i += 2)
        {
            byte id = payload[i];
            byte raw = payload[i + 1];
            switch (id)
            {
                case 1:
                    left = DecodeBud(raw);
                    any = true;
                    break;
                case 2:
                    right = DecodeBud(raw);
                    any = true;
                    break;
                case 3:
                    caseState = raw == 0 ? ChargingCaseState.Disconnected : ChargingCaseState.Connected;
                    any = true;
                    break;
            }
        }

        return any ? (left, right, caseState) : null;
    }

    private static EarbudPresenceState DecodeBud(byte raw) =>
        (raw & 0x03) != 0 ? EarbudPresenceState.OutOfCase : EarbudPresenceState.InCase;

    public static OverallEarbudsState ComputeOverall(EarbudPresenceState left, EarbudPresenceState right) => (left, right) switch
    {
        (EarbudPresenceState.OutOfCase, EarbudPresenceState.OutOfCase) => OverallEarbudsState.BothAvailable,
        (EarbudPresenceState.OutOfCase, EarbudPresenceState.InCase or EarbudPresenceState.Disconnected) => OverallEarbudsState.LeftOnly,
        (EarbudPresenceState.InCase or EarbudPresenceState.Disconnected, EarbudPresenceState.OutOfCase) => OverallEarbudsState.RightOnly,
        (EarbudPresenceState.InCase, EarbudPresenceState.InCase) => OverallEarbudsState.BothInCase,
        _ => OverallEarbudsState.Unknown
    };
}

public sealed record DeviceProfileInfo(
    string Name,
    Dictionary<int, int> SetBits,
    Dictionary<int, int> ReportedBits,
    List<AncLevel> Levels,
    List<(byte Id, string Name)> EqPresets)
{
    public int? BitForModeType(int modeType)
    {
        var matches = SetBits.Where(kv => kv.Value == modeType).Select(kv => kv.Key).ToList();
        if (matches.Count > 0) return matches.Min();
        matches = ReportedBits.Where(kv => kv.Value == modeType).Select(kv => kv.Key).ToList();
        return matches.Count > 0 ? matches.Min() : null;
    }

    public static DeviceProfileInfo ForProductId(string? productId) => productId switch
    {
        "065414" => new DeviceProfileInfo(
            "OnePlus Buds 4",
            new() { [0] = 1, [1] = 5, [2] = 2, [3] = 1, [4] = 4, [5] = 8, [6] = 3, [7] = 7, [8] = 2, [11] = 10 },
            new() { [0] = 1, [1] = 5, [2] = 2, [3] = 1, [4] = 4, [5] = 8, [6] = 3, [7] = 7, [8] = 2, [11] = 10 },
            new() { AncLevel.Smart, AncLevel.Max, AncLevel.Moderate, AncLevel.Mild, AncLevel.Adaptive },
            new() { (0, "Balanced"), (1, "Vocal"), (2, "Bass") }),
        _ => new DeviceProfileInfo(
            "Earbuds",
            new() { [0] = 1, [1] = 5, [2] = 2, [3] = 1, [8] = 2 },
            new() { [0] = 1, [1] = 5, [2] = 2, [3] = 1, [4] = 4, [5] = 8, [6] = 3, [7] = 7, [8] = 2, [11] = 10 },
            new(),
            new())
    };
}
