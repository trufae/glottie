using Glottie;

int failures = 0;

void check (bool condition, string what) {
    if (!condition) {
        stderr.printf ("FAIL %s\n", what);
        failures++;
    }
}

/** A gzip member with stored (uncompressed) DEFLATE blocks. */
uint8[] gzip_stored (uint8[] payload, bool with_name) {
    int blocks = payload.length / 65535 + 1;
    var out = new uint8[payload.length + 32 + blocks * 5 + (with_name ? 12 : 0)];
    int len = 0;
    out[len++] = 0x1F;
    out[len++] = 0x8B;
    out[len++] = 8;
    out[len++] = (uint8) (with_name ? 0x08 : 0x00);
    for (int i = 0; i < 6; i++) {
        out[len++] = 0;
    }
    if (with_name) {
        for (int i = 0; i < "fixture.tgs".length; i++) {
            out[len++] = (uint8) "fixture.tgs"[i];
        }
        out[len++] = 0;
    }
    int offset = 0;
    while (offset < payload.length) {
        int block = payload.length - offset;
        if (block > 65535) {
            block = 65535;
        }
        bool final = offset + block >= payload.length;
        out[len++] = (uint8) (final ? 1 : 0);
        out[len++] = (uint8) (block & 0xFF);
        out[len++] = (uint8) ((block >> 8) & 0xFF);
        int nlen = ~block & 0xFFFF;
        out[len++] = (uint8) (nlen & 0xFF);
        out[len++] = (uint8) ((nlen >> 8) & 0xFF);
        for (int i = 0; i < block; i++) {
            out[len++] = payload[offset + i];
        }
        offset += block;
    }
    uint32 crc = Glottie.Checksum.crc32 (payload);
    for (int shift = 0; shift < 32; shift += 8) {
        out[len++] = (uint8) ((crc >> shift) & 0xFF);
    }
    uint32 size = (uint32) payload.length;
    for (int shift = 0; shift < 32; shift += 8) {
        out[len++] = (uint8) ((size >> shift) & 0xFF);
    }
    return out[0:len];
}

int main () {
    var text = "The quick brown fox jumps over the lazy dog, twice. ".dup ();
    var payload = new uint8[text.length];
    for (int i = 0; i < text.length; i++) {
        payload[i] = (uint8) text[i];
    }

    var packed = gzip_stored (payload, true);
    var unpacked = Inflate.gunzip (packed, 1 << 20);
    check (unpacked.length == payload.length, "stored roundtrip length");
    bool same = true;
    for (int i = 0; i < payload.length && i < unpacked.length; i++) {
        if (payload[i] != unpacked[i]) {
            same = false;
        }
    }
    check (same, "stored roundtrip content");

    // gzip written by the system tool uses dynamic Huffman coding
    if (FileUtils.test ("fixtures/hello.tgs", 0)) {
        uint8[] data;
        try {
            data = Lottie.read_bytes ("fixtures/hello.tgs");
        } catch (GlottieError e) {
            stderr.printf ("FAIL reading fixture: %s\n", e.message);
            return 1;
        }
        var decoded = Inflate.gunzip (data, 1 << 20);
        var sb = new GLib.StringBuilder ();
        for (int i = 0; i < decoded.length; i++) {
            sb.append_c ((char) decoded[i]);
        }
        check (sb.str.has_prefix ("{\"w\":"), "dynamic huffman fixture decoded");
    }

    bool threw = false;
    try {
        Inflate.gunzip (new uint8[4], 1 << 20);
    } catch (InflateError e) {
        threw = true;
    }
    check (threw, "short input refused");

    if (failures == 0) {
        stdout.printf ("test_inflate: ok\n");
        return 0;
    }
    return 1;
}
