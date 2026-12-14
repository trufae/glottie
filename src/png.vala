/* PNG writer with a stored-block zlib stream. Enough for CLI output and test
 * fixtures; PNG's DEFLATE is optional compression, so no compressor needed. */

namespace Glottie {

internal class ByteBuilder {
    private uint8* data = null;
    private int len = 0;
    private int cap = 0;

    ~ByteBuilder () {
        GLib.free (data);
    }

    public int length {
        get { return len; }
    }

    private void reserve (int extra) {
        int want = len + extra;
        if (want <= cap) {
            return;
        }
        int next = cap < 256 ? 256 : cap;
        while (next < want) {
            next *= 2;
        }
        data = (uint8*) GLib.realloc (data, (size_t) next);
        cap = next;
    }

    public void add (int byte) {
        if (len == cap) {
            reserve (1);
        }
        data[len++] = (uint8) byte;
    }

    public void add_bytes (uint8[] bytes) {
        add_bytes_range (bytes, 0, bytes.length);
    }

    public void add_bytes_range (uint8[] bytes, int start, int count) {
        if (count <= 0) {
            return;
        }
        reserve (count);
        for (int i = 0; i < count; i++) {
            data[len + i] = bytes[start + i];
        }
        len += count;
    }

    public void add_be32 (uint32 value) {
        add ((int) ((value >> 24) & 0xFF));
        add ((int) ((value >> 16) & 0xFF));
        add ((int) ((value >> 8) & 0xFF));
        add ((int) (value & 0xFF));
    }

    public uint8[] take () {
        var builder = new uint8[len];
        for (int i = 0; i < len; i++) {
            builder[i] = data[i];
        }
        return builder;
    }
}

public class Png {
    private static uint8[] deflate_store (uint8[] raw) {
        var builder = new ByteBuilder ();
        builder.add (0x78);  // zlib: deflate, 32K window
        builder.add (0x01);
        int offset = 0;
        while (offset < raw.length) {
            int block = raw.length - offset;
            if (block > 65535) {
                block = 65535;
            }
            bool final = offset + block >= raw.length;
            builder.add (final ? 1 : 0);  // BFINAL + BTYPE 00, byte aligned
            int len = block;
            int nlen = ~len & 0xFFFF;
            builder.add (len & 0xFF);
            builder.add ((len >> 8) & 0xFF);
            builder.add (nlen & 0xFF);
            builder.add ((nlen >> 8) & 0xFF);
            builder.add_bytes_range (raw, offset, block);
            offset += block;
        }
        if (raw.length == 0) {
            builder.add (1);
            builder.add (0);
            builder.add (0);
            builder.add (0xFF);
            builder.add (0xFF);
        }
        uint32 adler = Checksum.adler32 (raw);
        builder.add_be32 (adler);
        return builder.take ();
    }

    private static void chunk (ByteBuilder builder, string type, uint8[] payload) {
        builder.add_be32 ((uint32) payload.length);
        var header = new uint8[4];
        for (int i = 0; i < 4; i++) {
            header[i] = (uint8) type[i];
        }
        builder.add_bytes (header);
        builder.add_bytes (payload);
        var crc_input = new uint8[4 + payload.length];
        for (int i = 0; i < 4; i++) {
            crc_input[i] = header[i];
        }
        for (int i = 0; i < payload.length; i++) {
            crc_input[4 + i] = payload[i];
        }
        builder.add_be32 (Checksum.crc32 (crc_input));
    }

    /** Straight RGBA bytes, top-down, 4 bytes per pixel. */
    public static uint8[] encode_rgba (uint8[] rgba, int width, int height) {
        var raw = new uint8[(width * 4 + 1) * height];
        int at = 0;
        for (int y = 0; y < height; y++) {
            raw[at++] = 0;  // filter: none
            int row = y * width * 4;
            for (int i = 0; i < width * 4; i++) {
                raw[at++] = rgba[row + i];
            }
        }
        var compressed = deflate_store (raw);

        var ihdr = new uint8[13];
        ihdr[0] = (uint8) ((width >> 24) & 0xFF);
        ihdr[1] = (uint8) ((width >> 16) & 0xFF);
        ihdr[2] = (uint8) ((width >> 8) & 0xFF);
        ihdr[3] = (uint8) (width & 0xFF);
        ihdr[4] = (uint8) ((height >> 24) & 0xFF);
        ihdr[5] = (uint8) ((height >> 16) & 0xFF);
        ihdr[6] = (uint8) ((height >> 8) & 0xFF);
        ihdr[7] = (uint8) (height & 0xFF);
        ihdr[8] = 8;   // bit depth
        ihdr[9] = 6;   // RGBA
        ihdr[10] = 0;  // deflate
        ihdr[11] = 0;  // adaptive filtering
        ihdr[12] = 0;  // no interlace

        var builder = new ByteBuilder ();
        builder.add (0x89);
        builder.add ('P');
        builder.add ('N');
        builder.add ('G');
        builder.add (0x0D);
        builder.add (0x0A);
        builder.add (0x1A);
        builder.add (0x0A);
        chunk (builder, "IHDR", ihdr);
        chunk (builder, "IDAT", compressed);
        chunk (builder, "IEND", new uint8[0]);
        return builder.take ();
    }
}

}
