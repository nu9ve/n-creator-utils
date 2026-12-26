using System.Buffers.Binary;

namespace Nu9ve.Stage;

/// <summary>A WAV in memory as Windows writes it, with other chunks before the ones that matter. Pure.</summary>
public static class StageWave
{
    /// <summary>
    /// Its stereo samples in −1…1. Null when it is not stereo PCM of 16 bits at <paramref name="rate"/>: at another rate
    /// everything would still sound, but slower, with every effect cut from the wrong place.
    /// </summary>
    public static float[]? Samples(ReadOnlySpan<byte> file, int rate)
    {
        if (file.Length < 12 || !file[..4].SequenceEqual("RIFF"u8)) return null;
        var known = false;
        for (var rest = file[12..]; rest.Length >= 8;)
        {
            var name = rest[..4];
            var size = BinaryPrimitives.ReadUInt32LittleEndian(rest[4..]);
            var body = rest[8..(int)Math.Min(rest.Length, 8L + size)];
            if (name.SequenceEqual("fmt "u8))
            {
                if (body.Length < 16 || BinaryPrimitives.ReadInt16LittleEndian(body[2..]) != 2 || BinaryPrimitives.ReadInt32LittleEndian(body[4..]) != rate
                    || BinaryPrimitives.ReadInt16LittleEndian(body[14..]) != 16) return null;
                known = true;
            }
            else if (name.SequenceEqual("data"u8))
            {
                if (!known) return null;
                var samples = new float[body.Length / 4 * 2];
                for (var i = 0; i < samples.Length; i++) samples[i] = BinaryPrimitives.ReadInt16LittleEndian(body[(i * 2)..]) / 32768f;
                return samples;
            }
            // Chunks start on an even byte.
            rest = rest[(int)Math.Min(rest.Length, 8L + size + (size & 1))..];
        }
        return null;
    }
}
