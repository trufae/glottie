/* `meta.stickerPack` metadata: which bot and which pack part a `.tgs` came from.
 * Read without building the animation, mirroring the Swift host's StickerPackRef. */

namespace Glottie {

public class PackRef {
    public string pack = "";
    public string part = "";
    public string? number = null;
    public string? bot = null;

    /** `/pack <pack> <n>` or `/pack <part>`, the message that asks the bot for the pack. */
    public string command () {
        if (number != null) {
            return "/pack %s %s".printf (pack, number);
        }
        return "/pack %s".printf (part);
    }

    public static PackRef? from_file (string path) throws GlottieError {
        uint8[] data = Lottie.read_bytes (path);
        uint8[] json;
        try {
            json = data.length > 2 && data[0] == 0x1F && data[1] == 0x8B
                ? Inflate.gunzip (data, 1 << 20)
                : data;
        } catch (InflateError e) {
            throw new GlottieError.INFLATE ("%s", e.message);
        }
        var text = new GLib.StringBuilder.sized (json.length + 1);
        for (int i = 0; i < json.length; i++) {
            text.append_c ((char) json[i]);
        }
        return parse (text.str);
    }

    public static PackRef? parse (string text) {
        Json root;
        try {
            root = Json.parse (text);
        } catch (JsonError e) {
            return null;
        }
        unowned Json? meta = root.get ("meta");
        if (meta == null) {
            return null;
        }
        unowned Json? entry = meta.get ("stickerPack");
        if (entry == null) {
            return null;
        }
        if ((int) entry.num ("v", 0) != 1) {
            return null;
        }
        string pack = entry.str ("pack");
        string part = entry.str ("part");
        if (!is_slug (pack) || !is_slug (part)) {
            return null;
        }
        var result = new PackRef ();
        result.pack = pack;
        result.part = part;
        if (entry.has ("n")) {
            string number = entry.str ("n");
            if (!is_number (number)) {
                return null;
            }
            result.number = number;
        }
        string bot = entry.str ("bot");
        if (bot != "") {
            result.bot = bot.strip ();
        }
        return result;
    }

    private static bool is_slug (string value) {
        if (value.length < 1 || value.length > 64) {
            return false;
        }
        for (int i = 0; i < value.length; i++) {
            char c = value[i];
            bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-'
                || c == '_';
            if (!ok) {
                return false;
            }
        }
        return true;
    }

    private static bool is_number (string value) {
        if (value.length < 1 || value.length > 12) {
            return false;
        }
        for (int i = 0; i < value.length; i++) {
            if (value[i] < '0' || value[i] > '9') {
                return false;
            }
        }
        return true;
    }
}

}
