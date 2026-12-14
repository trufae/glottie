using Glottie;

int failures = 0;

void check (bool condition, string what) {
    if (!condition) {
        stderr.printf ("FAIL %s\n", what);
        failures++;
    }
}

int main () {
    // meta.stickerPack
    PackRef? pack = null;
    try {
        pack = PackRef.from_file ("fixtures/packed.tgs");
    } catch (GlottieError e) {
        stderr.printf ("FAIL reading packed.tgs: %s\n", e.message);
        return 1;
    }
    check (pack != null, "pack ref parsed");
    if (pack != null) {
        check (pack.pack == "duck-tales", "pack slug");
        check (pack.part == "duck", "pack part");
        check (pack.number == "004", "pack number");
        check (pack.bot == "https://i.delta.chat/#ABC", "bot invite trimmed");
        check (pack.command () == "/pack duck-tales 004", "command with number");
    }

    check (PackRef.parse ("""{"w":1,"h":1,"meta":{"stickerPack":{"v":2,"pack":"a","part":"b"}}}""") == null,
        "wrong version refused");
    check (PackRef.parse ("""{"meta":{"stickerPack":{"v":1,"pack":"a b","part":"b"}}}""") == null,
        "bad slug refused");
    check (PackRef.parse ("""{"layers":[]}""") == null, "missing meta gives null");

    // refusals
    bool refused = false;
    try {
        Lottie.from_file ("fixtures/repeater.tgs");
    } catch (GlottieError e) {
        refused = true;
    }
    check (refused, "repeater sticker refused");

    refused = false;
    try {
        Lottie.from_bytes (new uint8[0]);
    } catch (GlottieError e) {
        refused = true;
    }
    check (refused, "empty input refused");

    refused = false;
    try {
        Lottie.from_bytes (new uint8[200 * 1024]);
    } catch (GlottieError e) {
        refused = true;
    }
    check (refused, "oversized input refused");

    // limits can be relaxed
    var limits = LottieLimits.permissive ();
    check (limits.max_file_bytes > 64 * 1024, "permissive limits");

    // plain JSON text input works without gzip
    Animation? animation = null;
    try {
        animation = Lottie.from_json_text (
            """{"w":64,"h":64,"fr":30,"ip":0,"op":30,"layers":[]}""");
    } catch (GlottieError e) {
        stderr.printf ("FAIL plain json: %s\n", e.message);
        return 1;
    }
    check (animation != null && animation.frame_count == 30, "plain json frame count");

    if (failures == 0) {
        stdout.printf ("test_meta: ok\n");
        return 0;
    }
    return 1;
}
