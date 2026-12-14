/* Pure Vala DEFLATE (RFC 1951) and gzip (RFC 1952) decoder.
 * Stored, fixed-Huffman and dynamic-Huffman blocks; output capped by the caller.
 * Written as a port of the classic canonical-Huffman decode loop, no zlib. */

namespace Glottie {

public errordomain InflateError {
    FORMAT,
    TOO_LARGE
}

internal class BitReader {
    private uint8[] data;
    private int pos;
    private int end;
    private ulong bits = 0;
    private int count = 0;

    public BitReader (uint8[] data, int start, int end) {
        this.data = data;
        this.pos = start;
        this.end = end;
    }

    /** Unsigned LSB-first bit read. */
    public int read (int need) throws InflateError {
        if (need == 0) {
            return 0;
        }
        while (count < need) {
            if (pos >= end) {
                throw new InflateError.FORMAT ("deflate stream ended early");
            }
            bits |= (ulong) data[pos++] << count;
            count += 8;
        }
        ulong mask = ((ulong) 1 << need) - 1;
        ulong value = bits & mask;
        bits >>= need;
        count -= need;
        return (int) value;
    }

    /** Drop the partial byte, as stored blocks require. */
    public void align_to_byte () {
        int drop = (8 - (count & 7)) & 7;
        bits >>= drop;
        count -= drop;
    }

    public int read_byte () throws InflateError {
        if (count >= 8) {
            int v = (int) (bits & 0xFF);
            bits >>= 8;
            count -= 8;
            return v;
        }
        if (pos >= end) {
            throw new InflateError.FORMAT ("deflate stream ended early");
        }
        return data[pos++];
    }
}

internal class Huffman {
    public int[] counts = new int[16];
    public int[] symbols = new int[0];

    public void build (int[] lengths, int n) {
        var c = new int[16];
        for (int i = 0; i < n; i++) {
            c[lengths[i]]++;
        }
        c[0] = 0;
        counts = c;
        var offsets = new int[16];
        for (int len = 1; len < 16; len++) {
            offsets[len] = offsets[len - 1] + counts[len - 1];
        }
        var sym = new int[n];
        for (int i = 0; i < n; i++) {
            if (lengths[i] != 0) {
                sym[offsets[lengths[i]]++] = i;
            }
        }
        symbols = sym;
    }

    public int decode (BitReader br) throws InflateError {
        int code = 0;
        int first = 0;
        int index = 0;
        for (int len = 1; len <= 15; len++) {
            code |= br.read (1);
            int count = counts[len];
            if (code - count < first) {
                int at = index + (code - first);
                if (at < 0 || at >= symbols.length) {
                    throw new InflateError.FORMAT ("bad huffman code");
                }
                return symbols[at];
            }
            index += count;
            first += count;
            first <<= 1;
            code <<= 1;
        }
        throw new InflateError.FORMAT ("invalid huffman code");
    }
}

internal class ByteSink {
    private uint8* data = null;
    private int len = 0;
    private int cap = 0;
    private int limit;

    public ByteSink (int limit) {
        this.limit = limit;
        int initial = limit < 4096 ? limit : 4096;
        if (initial < 16) {
            initial = 16;
        }
        data = (uint8*) GLib.malloc ((size_t) initial);
        cap = initial;
    }

    ~ByteSink () {
        GLib.free (data);
    }

    private void reserve (int extra) throws InflateError {
        int want = len + extra;
        if (want <= cap) {
            return;
        }
        if (want > limit) {
            throw new InflateError.TOO_LARGE ("inflated data exceeds %d bytes", limit);
        }
        int next = cap < 16 ? 16 : cap;
        while (next < want) {
            next *= 2;
        }
        if (next > limit) {
            next = limit;
        }
        data = (uint8*) GLib.realloc (data, (size_t) next);
        cap = next;
    }

    public int length {
        get { return len; }
    }

    public void add (int b) throws InflateError {
        if (len == cap) {
            reserve (1);
        }
        data[len++] = (uint8) b;
    }

    public void copy_back (int distance, int length) throws InflateError {
        if (distance <= 0 || distance > len) {
            throw new InflateError.FORMAT ("bad back-reference distance %d", distance);
        }
        if (len + length > limit) {
            throw new InflateError.TOO_LARGE ("inflated data exceeds %d bytes", limit);
        }
        if (len + length > cap) {
            reserve (length);
        }
        int src = len - distance;
        for (int i = 0; i < length; i++) {
            data[len++] = data[src + i];
        }
    }

    public uint8[] take () {
        var sink = new uint8[len];
        if (len > 0) {
            Memory.copy (sink, data, (size_t) len);
        }
        return sink;
    }
}

public class Inflate {
    private static int[]? cached_bases = null;

    private static void ensure_tables () {
        if (cached_bases != null) {
            return;
        }
        int[] bases = {
            3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
            35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
        };
        int[] extra = {
            0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
            3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
        };
        int[] dbases = {
            1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
            257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
            8193, 12289, 16385, 24577
        };
        int[] dextra = {
            0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
            7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
        };
        length_bases = bases;
        length_extras = extra;
        distance_bases = dbases;
        distance_extras = dextra;
        cached_bases = new int[1];
    }

    private static int[] length_bases;
    private static int[] length_extras;
    private static int[] distance_bases;
    private static int[] distance_extras;

    private static Huffman fixed_literal () {
        var lengths = new int[288];
        for (int i = 0; i < 144; i++) {
            lengths[i] = 8;
        }
        for (int i = 144; i < 256; i++) {
            lengths[i] = 9;
        }
        for (int i = 256; i < 280; i++) {
            lengths[i] = 7;
        }
        for (int i = 280; i < 288; i++) {
            lengths[i] = 8;
        }
        var h = new Huffman ();
        h.build (lengths, 288);
        return h;
    }

    private static Huffman fixed_distance () {
        var lengths = new int[30];
        for (int i = 0; i < 30; i++) {
            lengths[i] = 5;
        }
        var h = new Huffman ();
        h.build (lengths, 30);
        return h;
    }

    private static Huffman dynamic_literal (BitReader br, out Huffman? dist) throws InflateError {
        int hlit = br.read (5) + 257;
        int hdist = br.read (5) + 1;
        int hclen = br.read (4) + 4;

        int[] order = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };
        var code_lengths = new int[19];
        for (int i = 0; i < hclen; i++) {
            code_lengths[order[i]] = br.read (3);
        }
        var code_huffman = new Huffman ();
        code_huffman.build (code_lengths, 19);

        int total = hlit + hdist;
        var lengths = new int[total];
        int index = 0;
        while (index < total) {
            int symbol = code_huffman.decode (br);
            if (symbol < 16) {
                lengths[index++] = symbol;
                continue;
            }
            int repeat;
            int value = 0;
            if (symbol == 16) {
                if (index == 0) {
                    throw new InflateError.FORMAT ("repeat with no previous length");
                }
                value = lengths[index - 1];
                repeat = 3 + br.read (2);
            } else if (symbol == 17) {
                repeat = 3 + br.read (3);
            } else {
                repeat = 11 + br.read (7);
            }
            if (index + repeat > total) {
                throw new InflateError.FORMAT ("code length repeat overflows");
            }
            for (int i = 0; i < repeat; i++) {
                lengths[index++] = value;
            }
        }

        var lit_lengths = new int[hlit];
        for (int i = 0; i < hlit; i++) {
            lit_lengths[i] = lengths[i];
        }
        var dist_lengths = new int[hdist];
        for (int i = 0; i < hdist; i++) {
            dist_lengths[i] = lengths[hlit + i];
        }

        var lit = new Huffman ();
        lit.build (lit_lengths, hlit);
        var d = new Huffman ();
        d.build (dist_lengths, hdist);
        dist = d;
        return lit;
    }

    private static void inflate_block (
        BitReader br, ByteSink sink, Huffman lit, Huffman dist
    ) throws InflateError {
        ensure_tables ();
        unowned int[] bases = length_bases;
        unowned int[] extra = length_extras;
        unowned int[] dbases = distance_bases;
        unowned int[] dextra = distance_extras;

        while (true) {
            int symbol = lit.decode (br);
            if (symbol < 256) {
                sink.add (symbol);
                continue;
            }
            if (symbol == 256) {
                return;
            }
            int li = symbol - 257;
            if (li < 0 || li >= bases.length) {
                throw new InflateError.FORMAT ("bad length symbol %d", symbol);
            }
            int length = bases[li] + br.read (extra[li]);
            int dsym = dist.decode (br);
            if (dsym < 0 || dsym >= dbases.length) {
                throw new InflateError.FORMAT ("bad distance symbol %d", dsym);
            }
            int distance = dbases[dsym] + br.read (dextra[dsym]);
            sink.copy_back (distance, length);
        }
    }

    /** Raw DEFLATE stream from `start` up to (not including) `end`, capped at `limit` bytes. */
    public static uint8[] raw (uint8[] data, int start, int end, int limit) throws InflateError {
        var br = new BitReader (data, start, end);
        var sink = new ByteSink (limit);
        bool last = false;
        while (!last) {
            last = br.read (1) == 1;
            int type = br.read (2);
            switch (type) {
            case 0:
            {
                br.align_to_byte ();
                int len = br.read_byte () | (br.read_byte () << 8);
                int nlen = br.read_byte () | (br.read_byte () << 8);
                if (len != (~nlen & 0xFFFF)) {
                    throw new InflateError.FORMAT ("stored block length mismatch");
                }
                for (int i = 0; i < len; i++) {
                    sink.add (br.read_byte ());
                }
                break;
            }
            case 1:
                inflate_block (br, sink, fixed_literal (), fixed_distance ());
                break;
            case 2:
            {
                Huffman? dist = null;
                var lit = dynamic_literal (br, out dist);
                if (dist == null) {
                    throw new InflateError.FORMAT ("dynamic block without distance table");
                }
                inflate_block (br, sink, lit, dist);
                break;
            }
            default:
                throw new InflateError.FORMAT ("invalid block type 3");
            }
        }
        return sink.take ();
    }

    /** One gzip member (RFC 1952): header walk, DEFLATE payload, capped output. */
    public static uint8[] gunzip (uint8[] data, int limit) throws InflateError {
        if (data.length < 18) {
            throw new InflateError.FORMAT ("too short for gzip");
        }
        if (data[0] != 0x1F || data[1] != 0x8B || data[2] != 8) {
            throw new InflateError.FORMAT ("not a gzip member");
        }
        int flags = data[3];
        int offset = 10;
        if ((flags & 0x04) != 0) {
            if (offset + 2 > data.length) {
                throw new InflateError.FORMAT ("truncated extra field");
            }
            int extra_len = data[offset] | (data[offset + 1] << 8);
            offset += 2 + extra_len;
        }
        for (int i = 0; i < 2; i++) {
            int flag = i == 0 ? 0x08 : 0x10;
            if ((flags & flag) == 0) {
                continue;
            }
            while (offset < data.length && data[offset] != 0) {
                offset++;
            }
            offset++;
        }
        if ((flags & 0x02) != 0) {
            offset += 2;
        }
        int end = data.length - 8;
        if (offset >= end) {
            throw new InflateError.FORMAT ("empty gzip payload");
        }
        return raw (data, offset, end, limit);
    }
}

}
