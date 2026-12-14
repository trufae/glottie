/* Lottie JSON -> model, with the same defensive budgets the Swift host applies
 * (gzip member, 1 MB expanded, layer/shape/depth caps, no repeaters, no image
 * assets, no expression strings). */

namespace Glottie {

public class LottieLimits {
    /** Packed `.tgs` size cap. Real Telegram stickers stay under 64 KiB. */
    public int max_file_bytes = 64 * 1024;
    /** Expanded JSON cap. */
    public int max_json_bytes = 1 << 20;
    public double max_side = 1536.0;
    public int max_frames = 600;
    public double max_framerate = 360.0;
    public double max_duration = 9.0;
    public int max_layers = 2000;
    public int max_shapes = 20000;
    public int max_nesting = 8;

    public static LottieLimits permissive () {
        var l = new LottieLimits ();
        l.max_file_bytes = 64 << 20;
        l.max_json_bytes = 64 << 20;
        l.max_layers = 100000;
        l.max_shapes = 500000;
        return l;
    }
}

public class Lottie {
    /** Gunzip + parse + validate. Throws `GlottieError` with a reason when refused. */
    public static Animation from_bytes (uint8[] packed, LottieLimits? limits = null) throws GlottieError {
        unowned LottieLimits lim = limits ?? default_limits ();
        if (packed.length == 0) {
            throw new GlottieError.LOTTIE ("empty sticker");
        }
        if (packed.length > lim.max_file_bytes) {
            throw new GlottieError.LOTTIE ("packed size %d exceeds %d", packed.length, lim.max_file_bytes);
        }
        uint8[] json;
        try {
            json = packed[0] == 0x1F && packed[1] == 0x8B
                ? Inflate.gunzip (packed, lim.max_json_bytes)
                : (uint8[]) packed;
        } catch (InflateError e) {
            throw new GlottieError.INFLATE ("%s", e.message);
        }
        string text = bytes_to_string (json);
        return from_json_text (text, lim, Checksum.content_hash (json));
    }

    public static Animation from_json_text (string text, LottieLimits? limits = null, uint64 hash = 0) throws GlottieError {
        unowned LottieLimits lim = limits ?? default_limits ();
        Json root;
        try {
            root = Json.parse (text);
        } catch (JsonError e) {
            throw new GlottieError.JSON ("%s", e.message);
        }
        var check = new PlainCheck (lim);
        check.walk (root, 0);
        if (check.reason != null) {
            throw new GlottieError.LOTTIE ("%s", check.reason);
        }

        var anim = new Animation ();
        anim.name = root.str ("nm");
        anim.version = root.str ("v");
        anim.width = root.num ("w");
        anim.height = root.num ("h");
        anim.framerate = root.num ("fr", 30);
        anim.in_point = root.num ("ip", 0);
        anim.out_point = root.num ("op", 0);
        anim.content_hash = hash;
        if (anim.width <= 0 || anim.height <= 0 || anim.width > lim.max_side || anim.height > lim.max_side) {
            throw new GlottieError.LOTTIE ("bad canvas %gx%g", anim.width, anim.height);
        }
        if (anim.out_point <= anim.in_point) {
            throw new GlottieError.LOTTIE ("empty timeline");
        }
        if (anim.framerate <= 0 || anim.framerate > lim.max_framerate) {
            throw new GlottieError.LOTTIE ("bad framerate %g", anim.framerate);
        }
        if (anim.out_point - anim.in_point > lim.max_frames || anim.duration > lim.max_duration) {
            throw new GlottieError.LOTTIE ("sticker too long");
        }

        anim.root.width = anim.width;
        anim.root.height = anim.height;
        unowned Json? layers = root.get ("layers");
        if (layers != null && layers.is_array ()) {
            parse_layers (layers, anim.root, lim);
        }

        unowned Json? assets = root.get ("assets");
        if (assets != null && assets.is_array () && assets.items != null) {
            foreach (unowned Json asset in assets.items) {
                unowned Json? comp_layers = asset.get ("layers");
                if (comp_layers == null || !comp_layers.is_array ()) {
                    continue;  // image asset, already refused by PlainCheck
                }
                var comp = new Comp ();
                comp.id = asset.str ("id");
                comp.width = asset.num ("w", anim.width);
                comp.height = asset.num ("h", anim.height);
                parse_layers (comp_layers, comp, lim);
                anim.assets.append (comp);
            }
        }

        anim.count_limits ();
        if (anim.layer_count > lim.max_layers) {
            throw new GlottieError.LOTTIE ("too many layers (%d)", anim.layer_count);
        }
        if (anim.shape_count > lim.max_shapes) {
            throw new GlottieError.LOTTIE ("too many shapes (%d)", anim.shape_count);
        }
        return anim;
    }

    public static Animation from_file (string path, LottieLimits? limits = null) throws GlottieError {
        return from_bytes (read_bytes (path), limits);
    }

    /** Raw file bytes; gzip content must not go through a UTF-8 string. */
    public static uint8[] read_bytes (string path) throws GlottieError {
        string text;
        size_t length = 0;
        try {
            FileUtils.get_contents (path, out text, out length);
        } catch (FileError e) {
            throw new GlottieError.IO ("%s", e.message);
        }
        int count = (int) length;
        var data = new uint8[count];
        for (int i = 0; i < count; i++) {
            data[i] = (uint8) text[i];
        }
        return data;
    }

    private static LottieLimits? shared_defaults = null;

    private static unowned LottieLimits default_limits () {
        if (shared_defaults == null) {
            shared_defaults = new LottieLimits ();
        }
        return shared_defaults;
    }

    private static string bytes_to_string (uint8[] data) {
        var sb = new GLib.StringBuilder.sized (data.length + 1);
        for (int i = 0; i < data.length; i++) {
            sb.append_c ((char) data[i]);
        }
        return sb.str;
    }

    private static void parse_layers (Json array, Comp comp, LottieLimits lim) {
        if (array.items == null) {
            return;
        }
        foreach (unowned Json entry in array.items) {
            if (!entry.is_object ()) {
                continue;
            }
            var layer = new Layer ();
            layer.type = (int) entry.num ("ty", 0);
            layer.name = entry.str ("nm");
            layer.index = (int) entry.num ("ind", 0);
            layer.parent = (int) entry.num ("parent", 0);
            layer.in_point = entry.num ("ip", 0);
            layer.out_point = entry.num ("op", 1e9);
            layer.start_time = entry.num ("st", 0);
            layer.time_stretch = entry.num ("sr", 1);
            if (layer.time_stretch == 0) {
                layer.time_stretch = 1;
            }
            layer.hidden = entry.flag ("hd");
            layer.ref_id = entry.str ("refId");
            layer.matte_type = (int) entry.num ("tt", 0);
            layer.matte_source = entry.flag ("td");
            layer.blend_mode = (int) entry.num ("bm", 0);

            unowned Json? ks = entry.get ("ks");
            if (ks != null) {
                layer.anchor = parse_prop (ks.get ("a"));
                layer.position = parse_prop (ks.get ("p"));
                layer.scale = parse_prop (ks.get ("s"));
                layer.rotation = parse_prop (ks.get ("r"));
                layer.opacity = parse_prop (ks.get ("o"));
                layer.skew = parse_prop (ks.get ("sk"));
                layer.skew_axis = parse_prop (ks.get ("sa"));
            }

            layer.solid_w = entry.num ("sw", 0);
            layer.solid_h = entry.num ("sh", 0);
            string sc = entry.str ("sc");
            if (sc.length >= 7 && sc[0] == '#') {
                layer.solid_color = parse_hex_color (sc);
            }

            unowned Json? shapes = entry.get ("shapes");
            if (shapes != null && shapes.is_array () && shapes.items != null) {
                foreach (unowned Json shape in shapes.items) {
                    var item = parse_shape (shape, lim);
                    if (item != null) {
                        layer.shapes.append (item);
                    }
                }
            }

            unowned Json? masks = entry.get ("masksProperties");
            if (masks != null && masks.is_array () && masks.items != null) {
                foreach (unowned Json mask_json in masks.items) {
                    var mask = new Mask ();
                    mask.path = parse_path_prop (mask_json.get ("pt"));
                    mask.mode = (int) parse_mode (mask_json.str ("mode", "a"));
                    mask.opacity = parse_prop (mask_json.get ("o"));
                    mask.inverted = mask_json.flag ("inv");
                    layer.masks.append (mask);
                }
            }

            comp.layers.append (layer);
        }
    }

    /** Lottie writes mask modes as names, older files as enum numbers. */
    private static double parse_mode (string mode) {
        switch (mode) {
        case "n":
            return 0;
        case "a":
            return 1;
        case "s":
            return 2;
        case "i":
            return 3;
        case "l":
            return 4;
        case "d":
            return 5;
        default:
            return 1;
        }
    }

    private static double[] parse_hex_color (string hex) {
        var out = new double[4];
        out[3] = 1.0;
        for (int i = 0; i < 3; i++) {
            int value = 0;
            for (int k = 0; k < 2; k++) {
                char c = hex[1 + i * 2 + k];
                int digit;
                if (c >= '0' && c <= '9') {
                    digit = c - '0';
                } else if (c >= 'a' && c <= 'f') {
                    digit = 10 + (c - 'a');
                } else if (c >= 'A' && c <= 'F') {
                    digit = 10 + (c - 'A');
                } else {
                    digit = 0;
                }
                value = value * 16 + digit;
            }
            out[i] = value / 255.0;
        }
        return out;
    }

    private static ShapeItem? parse_shape (Json json, LottieLimits lim) {
        if (!json.is_object ()) {
            return null;
        }
        string ty = json.str ("ty");
        var item = new ShapeItem ();
        item.ty = ty;
        item.name = json.str ("nm");
        switch (ty) {
        case "gr":
            unowned Json? it = json.get ("it");
            if (it == null || it.items == null) {
                return null;
            }
            foreach (unowned Json child_json in it.items) {
                var child = parse_shape (child_json, lim);
                if (child == null) {
                    continue;
                }
                if (child.ty == "tr") {
                    item.g_anchor = child.g_anchor;
                    item.g_position = child.g_position;
                    item.g_scale = child.g_scale;
                    item.g_rotation = child.g_rotation;
                    item.g_opacity = child.g_opacity;
                    item.g_skew = child.g_skew;
                    item.g_skew_axis = child.g_skew_axis;
                    continue;
                }
                item.items.append (child);
            }
            return item;
        case "rc":
            item.position = parse_prop (json.get ("p"));
            item.size = parse_prop (json.get ("s"));
            item.roundness = parse_prop (json.get ("r"));
            return item;
        case "el":
            item.position = parse_prop (json.get ("p"));
            item.size = parse_prop (json.get ("s"));
            return item;
        case "sh":
            item.path = parse_path_prop (json.get ("ks"));
            return item;
        case "sr":
            item.position = parse_prop (json.get ("p"));
            item.outer_radius = parse_prop (json.get ("r"));
            item.inner_radius = parse_prop (json.get ("ir"));
            item.star_rotation = parse_prop (json.get ("or"));
            item.point_count = parse_prop (json.get ("pt"));
            item.star_type = parse_prop (json.get ("sy"));
            return item;
        case "fl":
            item.color = parse_prop (json.get ("c"));
            item.opacity = parse_prop (json.get ("o"));
            item.fill_rule = (int) json.num ("r", 0);
            return item;
        case "st":
            item.color = parse_prop (json.get ("c"));
            item.opacity = parse_prop (json.get ("o"));
            item.stroke_width = parse_prop (json.get ("w"));
            item.line_cap = (int) json.num ("lc", 0);
            item.line_join = (int) json.num ("lj", 0);
            item.miter_limit = json.num ("ml", 4);
            parse_dashes (json, item);
            return item;
        case "gf":
        case "gs":
        {
            item.opacity = parse_prop (json.get ("o"));
            item.grad_start = parse_prop (json.get ("s"));
            item.grad_end = parse_prop (json.get ("e"));
            item.grad_type = (int) json.num ("t", 1);
            item.grad_highlight = parse_prop (json.get ("h"));
            unowned Json? g = json.get ("g");
            if (g != null) {
                item.grad_count = g.num ("p", 0);
                item.grad_stops = parse_prop (g.get ("k"));
            }
            if (ty == "gs") {
                item.stroke_width = parse_prop (json.get ("w"));
                item.line_cap = (int) json.num ("lc", 0);
                item.line_join = (int) json.num ("lj", 0);
                item.miter_limit = json.num ("ml", 4);
                parse_dashes (json, item);
            }
            return item;
        }
        case "tr":
        {
            var tr = new ShapeItem ();
            tr.ty = "tr";
            tr.g_anchor = parse_prop (json.get ("a"));
            tr.g_position = parse_prop (json.get ("p"));
            tr.g_scale = parse_prop (json.get ("s"));
            tr.g_rotation = parse_prop (json.get ("r"));
            tr.g_opacity = parse_prop (json.get ("o"));
            tr.g_skew = parse_prop (json.get ("sk"));
            tr.g_skew_axis = parse_prop (json.get ("sa"));
            return tr;
        }
        case "tm":
            item.trim_start = parse_prop (json.get ("s"));
            item.trim_end = parse_prop (json.get ("e"));
            item.trim_offset = parse_prop (json.get ("o"));
            item.trim_mode = (int) json.num ("m", 1);
            return item;
        case "mm":
        case "rp":
            return null;  // merge paths and repeaters are not supported
        default:
            return null;
        }
    }

    private static void parse_dashes (Json json, ShapeItem item) {
        unowned Json? d = json.get ("d");
        item.dash_offset = parse_prop (json.get ("o"));
        if (d == null || d.items == null) {
            return;
        }
        foreach (unowned Json entry in d.items) {
            unowned Json? v = entry.get ("v");
            var prop = parse_prop (v);
            if (prop != null) {
                item.dashes.append (prop);
            }
        }
    }

    /** `{"a":0,"k":…}` or a bare number/array or `{"s":true,"x":…,"y":…}`. */
    private static Prop? parse_prop (Json? json) {
        if (json == null) {
            return null;
        }
        var prop = new Prop ();
        if (json.is_number ()) {
            prop.value = json.numbers ();
            prop.dims = 1;
            return prop;
        }
        if (json.is_array ()) {
            prop.value = json.numbers ();
            prop.dims = prop.value.length;
            return prop;
        }
        if (!json.is_object ()) {
            return null;
        }
        if (!json.flag ("a")) {
            unowned Json? k = json.get ("k");
            if (k == null) {
                return null;
            }
            if (k.is_string ()) {
                return null;  // expression, refused earlier by PlainCheck
            }
            prop.value = k.numbers ();
            prop.dims = prop.value.length;
            return prop;
        }
        unowned Json? k = json.get ("k");
        if (k == null || !k.is_array () || k.items == null) {
            return null;
        }
        prop.animated = true;
        foreach (unowned Json entry in k.items) {
            if (!entry.is_object ()) {
                continue;
            }
            var kf = new Keyframe ();
            kf.time = entry.num ("t", 0);
            unowned Json? s = entry.get ("s");
            kf.start = s != null ? s.numbers () : new double[0];
            unowned Json? e = entry.get ("e");
            if (e != null) {
                kf.end = e.numbers ();
                kf.has_end = kf.end.length > 0;
            }
            kf.hold = entry.flag ("h");
            unowned Json? o = entry.get ("o");
            unowned Json? i = entry.get ("i");
            if (o != null && i != null && o.is_object () && i.is_object ()) {
                kf.out_x = o.num ("x", 0.333);
                kf.out_y = o.num ("y", 0.333);
                kf.in_x = i.num ("x", 0.667);
                kf.in_y = i.num ("y", 0.667);
                kf.eased = true;
            }
            prop.keys.append (kf);
        }
        if (prop.keys.length () == 0) {
            return null;
        }
        sort_keyframes (prop);
        return prop;
    }

    /** Lottie writes keyframes in order, but cheap files exist: insertion sort. */
    private static void sort_keyframes (Prop prop) {
        int n = (int) prop.keys.length ();
        if (n < 2) {
            return;
        }
        var frames = new Keyframe[n];
        int at = 0;
        foreach (unowned Keyframe kf in prop.keys) {
            frames[at++] = kf;
        }
        for (int i = 1; i < n; i++) {
            var key = frames[i];
            int j = i - 1;
            while (j >= 0 && frames[j].time > key.time) {
                frames[j + 1] = frames[j];
                j--;
            }
            frames[j + 1] = key;
        }
        prop.keys = new GLib.List<Keyframe> ();
        for (int i = 0; i < n; i++) {
            prop.keys.append (frames[i]);
        }
    }

    private static PathProp? parse_path_prop (Json? json) {
        if (json == null) {
            return null;
        }
        var prop = new PathProp ();
        if (!json.is_object ()) {
            return null;
        }
        if (!json.flag ("a")) {
            prop.value = parse_path_data (json.get ("k"));
            return prop.value == null ? null : prop;
        }
        unowned Json? k = json.get ("k");
        if (k == null || !k.is_array () || k.items == null) {
            return null;
        }
        prop.animated = true;
        foreach (unowned Json entry in k.items) {
            var key = new PathKey ();
            key.time = entry.num ("t", 0);
            var data = parse_path_data (entry.get ("s"));
            key.data = data ?? new PathData ();
            prop.keys.append (key);
        }
        if (prop.keys.length () == 0) {
            return null;
        }
        return prop;
    }

    /** Shape object, or an array of shape objects (one per subpath). */
    private static PathData? parse_path_data (Json? json) {
        if (json == null) {
            return null;
        }
        var data = new PathData ();
        if (json.is_array ()) {
            if (json.items == null) {
                return null;
            }
            foreach (unowned Json entry in json.items) {
                var sub = parse_subpath (entry);
                if (sub != null) {
                    data.subpaths.append (sub);
                }
            }
        } else if (json.is_object ()) {
            var sub = parse_subpath (json);
            if (sub != null) {
                data.subpaths.append (sub);
            }
        }
        return data.subpaths.length () == 0 ? null : data;
    }

    private static SubPath? parse_subpath (Json json) {
        unowned Json? v = json.get ("v");
        if (v == null || !v.is_array () || v.items == null) {
            return null;
        }
        unowned Json? i = json.get ("i");
        unowned Json? o = json.get ("o");
        var sub = new SubPath ();
        sub.closed = json.flag ("c");
        int count = v.count ();
        for (int index = 0; index < count; index++) {
            double px = 0;
            double py = 0;
            double ix = 0;
            double iy = 0;
            double ox = 0;
            double oy = 0;
            if (!read_pair (v.at (index), out px, out py)) {
                continue;
            }
            // Lottie tangents are offsets from the vertex; the model keeps them absolute.
            if (i == null || !read_pair (i.at (index), out ix, out iy)) {
                ix = 0;
                iy = 0;
            }
            if (o == null || !read_pair (o.at (index), out ox, out oy)) {
                ox = 0;
                oy = 0;
            }
            sub.vertices.append (new PathVertex (px, py, px + ix, py + iy, px + ox, py + oy));
        }
        return sub.vertices.length () == 0 ? null : sub;
    }

    private static bool read_pair (Json? json, out double x, out double y) {
        x = 0;
        y = 0;
        if (json == null || !json.is_array ()) {
            return false;
        }
        unowned Json? first = json.at (0);
        unowned Json? second = json.at (1);
        if (first == null) {
            return false;
        }
        x = first.scalar ();
        y = second != null ? second.scalar () : 0;
        return true;
    }
}

/** Refuses stickers the renderer will not handle, before any allocation. */
internal class PlainCheck {
    private LottieLimits limits;
    public string? reason = null;

    public PlainCheck (LottieLimits limits) {
        this.limits = limits;
    }

    public void walk (Json node, int depth) {
        if (reason != null) {
            return;
        }
        if (depth > limits.max_nesting + 40) {
            reason = "JSON nested too deep";
            return;
        }
        if (node.kind == Json.Kind.ARRAY) {
            if (node.items == null) {
                return;
            }
            foreach (unowned Json item in node.items) {
                walk (item, depth + 1);
            }
            return;
        }
        if (node.kind != Json.Kind.OBJECT) {
            return;
        }
        string ty = node.str ("ty");
        if (ty == "rp") {
            reason = "repeaters are not supported";
            return;
        }
        if (ty == "mm") {
            return;
        }
        unowned Json? ty_json = node.get ("ty");
        if (ty_json != null && ty_json.is_number ()) {
            int layer_type = (int) ty_json.number;
            if (layer_type == 2) {
                reason = "image layers are not supported";
                return;
            }
            if (layer_type == 5) {
                reason = "text layers are not supported";
                return;
            }
        }
        unowned Json? x = node.get ("x");
        if (x != null && x.is_string ()) {
            reason = "Lottie expressions are not supported";
            return;
        }
        unowned Json? p = node.get ("p");
        unowned Json? layers = node.get ("layers");
        if (p != null && layers == null && node.get ("w") != null && node.get ("h") != null) {
            reason = "image assets are not supported";
            return;
        }
        if (node.members == null) {
            return;
        }
        foreach (unowned Json.Member member in node.members) {
            walk (member.value, depth + 1);
        }
    }
}

}
