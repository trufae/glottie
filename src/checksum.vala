/* CRC-32 / Adler-32 and a stable 64-bit content hash used for cache keys. */

namespace Glottie {

public class Checksum {
    private static uint32[]? crc_table = null;

    private static uint32[] table () {
        if (crc_table != null) {
            return crc_table;
        }
        var t = new uint32[256];
        for (uint32 n = 0; n < 256; n++) {
            uint32 c = n;
            for (int k = 0; k < 8; k++) {
                c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            }
            t[n] = c;
        }
        crc_table = t;
        return t;
    }

    public static uint32 crc32 (uint8[] data, int start = 0, int len = -1) {
        uint32[] t = table ();
        int end = len < 0 ? data.length : start + len;
        uint32 c = 0xFFFFFFFFu;
        for (int i = start; i < end; i++) {
            c = t[(c ^ data[i]) & 0xFF] ^ (c >> 8);
        }
        return c ^ 0xFFFFFFFFu;
    }

    public static uint32 adler32 (uint8[] data) {
        uint32 a = 1;
        uint32 b = 0;
        for (int i = 0; i < data.length; i++) {
            a = (a + data[i]) % 65521;
            b = (b + a) % 65521;
        }
        return (b << 16) | a;
    }

    /** FNV-1a 64: cheap, stable across runs, good enough for frame cache keys. */
    public static uint64 content_hash (uint8[] data) {
        uint64 h = 0xcbf29ce484222325;
        for (int i = 0; i < data.length; i++) {
            h ^= data[i];
            h *= 0x100000001b3;
        }
        return h;
    }

    public static string hex64 (uint64 v) {
        const string digits = "0123456789abcdef";
        var sb = new GLib.StringBuilder ();
        for (int shift = 60; shift >= 0; shift -= 4) {
            uint nibble = (uint) ((v >> shift) & 0xF);
            sb.append_c (digits[nibble]);
        }
        return sb.str;
    }
}

}
