/* Lottie data model: animated properties with bezier easing, shape paths,
 * shape items, layers, comps. Evaluation only; parsing lives in parser.vala. */

namespace Glottie {

public errordomain GlottieError {
    IO,
    INFLATE,
    JSON,
    LOTTIE,
    ARGS
}

/** One keyframe of a numeric property. */
public class Keyframe {
    public double time = 0;
    public double[] start;
    public double[] end;
    public bool has_end = false;
    public bool hold = false;
    public bool eased = false;
    public double out_x = 0.333;
    public double out_y = 0.333;
    public double in_x = 0.667;
    public double in_y = 0.667;
}

/** A Lottie property: either a static value or a keyframe list, in frames. */
public class Prop {
    public bool animated = false;
    public double[] value;
    public GLib.List<Keyframe> keys;
    public int dims = 1;

    public Prop () {
        value = new double[0];
        keys = new GLib.List<Keyframe> ();
    }

    public static Prop constant (double v) {
        var p = new Prop ();
        var arr = new double[1];
        arr[0] = v;
        p.value = arr;
        p.dims = 1;
        return p;
    }

    public static Prop constant2 (double x, double y) {
        var p = new Prop ();
        var arr = new double[2];
        arr[0] = x;
        arr[1] = y;
        p.value = arr;
        p.dims = 2;
        return p;
    }

    public double scalar_at (double t) {
        double[] values;
        evaluate (t, out values);
        return values.length > 0 ? values[0] : 0.0;
    }

    public void evaluate (double t, out double[] out_values) {
        if (!animated || keys.length () == 0) {
            out_values = value;
            return;
        }
        var first = keys.nth_data (0);
        if (t <= first.time) {
            out_values = first.start;
            return;
        }
        var last = keys.nth_data (keys.length () - 1);
        if (t >= last.time) {
            out_values = last.start;
            return;
        }
        unowned Keyframe? kf = null;
        unowned Keyframe? next = null;
        int count = (int) keys.length ();
        for (int i = 0; i < count; i++) {
            unowned Keyframe item = keys.nth_data (i);
            if (item.time > t) {
                next = item;
                break;
            }
            kf = item;
        }
        if (kf == null || next == null) {
            out_values = value;
            return;
        }
        double span = next.time - kf.time;
        double p = span > 0 ? (t - kf.time) / span : 1.0;
        if (kf.hold) {
            p = 0.0;
        } else if (kf.eased) {
            p = ease (kf.out_x, kf.out_y, kf.in_x, kf.in_y, p);
        }
        double[] from = kf.start;
        double[] to = kf.has_end ? kf.end : next.start;
        int n = from.length;
        if (to.length < n) {
            n = to.length;
        }
        var result = new double[from.length];
        for (int i = 0; i < from.length; i++) {
            double target = i < n ? to[i] : from[i];
            result[i] = from[i] + (target - from[i]) * p;
        }
        out_values = result;
    }

    /** Cubic bezier easing: solve x(u) = p, answer y(u). */
    public static double ease (double x1, double y1, double x2, double y2, double p) {
        if (p <= 0) {
            return 0;
        }
        if (p >= 1) {
            return 1;
        }
        double u = p;
        for (int i = 0; i < 8; i++) {
            double x = bezier (x1, x2, u) - p;
            if (Math.fabs (x) < 1e-6) {
                break;
            }
            double d = bezier_slope (x1, x2, u);
            if (Math.fabs (d) < 1e-6) {
                break;
            }
            u -= x / d;
            if (u < 0.0) {
                u = 0.0;
            } else if (u > 1.0) {
                u = 1.0;
            }
        }
        // Bisection fallback keeps monotonicity even for wild control points.
        double lo = 0.0;
        double hi = 1.0;
        for (int i = 0; i < 20; i++) {
            double x = bezier (x1, x2, u);
            if (Math.fabs (x - p) < 1e-6) {
                break;
            }
            if (x < p) {
                lo = u;
            } else {
                hi = u;
            }
            u = (lo + hi) * 0.5;
        }
        return bezier (y1, y2, u);
    }

    private static double bezier (double c1, double c2, double u) {
        double v = 1.0 - u;
        return 3 * v * v * u * c1 + 3 * v * u * u * c2 + u * u * u;
    }

    private static double bezier_slope (double c1, double c2, double u) {
        double v = 1.0 - u;
        return 3 * v * v * c1 + 6 * v * u * (c2 - c1) + 3 * u * u * (1 - c2);
    }
}

/** One vertex of a Lottie bezier path; tangents are absolute coordinates. */
public class PathVertex {
    public double x;
    public double y;
    public double in_x;
    public double in_y;
    public double out_x;
    public double out_y;

    public PathVertex (double x, double y, double in_x, double in_y, double out_x, double out_y) {
        this.x = x;
        this.y = y;
        this.in_x = in_x;
        this.in_y = in_y;
        this.out_x = out_x;
        this.out_y = out_y;
    }

    public PathVertex copy () {
        return new PathVertex (x, y, in_x, in_y, out_x, out_y);
    }
}

public class SubPath {
    public GLib.List<PathVertex> vertices;
    public bool closed = false;

    public SubPath () {
        vertices = new GLib.List<PathVertex> ();
    }
}

public class PathData {
    public GLib.List<SubPath> subpaths;

    public PathData () {
        subpaths = new GLib.List<SubPath> ();
    }

    public bool is_empty () {
        return subpaths.length () == 0;
    }
}

public class PathKey {
    public double time = 0;
    public PathData data;
}

/** A shape path property: static path or morphing keyframes. */
public class PathProp {
    public bool animated = false;
    public PathData? value = null;
    public GLib.List<PathKey> keys;

    public PathProp () {
        keys = new GLib.List<PathKey> ();
    }

    public PathData? evaluate (double t) {
        if (!animated || keys.length () == 0) {
            return value;
        }
        unowned PathKey? kf = null;
        unowned PathKey? next = null;
        int count = (int) keys.length ();
        for (int i = 0; i < count; i++) {
            unowned PathKey item = keys.nth_data (i);
            if (item.time > t) {
                next = item;
                break;
            }
            kf = item;
        }
        if (kf == null) {
            return keys.nth_data (0).data;
        }
        if (next == null) {
            return kf.data;
        }
        double span = next.time - kf.time;
        if (span <= 0) {
            return kf.data;
        }
        double p = clamp01 ((t - kf.time) / span);
        return morph (kf.data, next.data, p) ?? kf.data;
    }

    /** Linear vertex interpolation when both paths have the same topology. */
    private static PathData? morph (PathData from, PathData to, double p) {
        if (from.subpaths.length () != to.subpaths.length ()) {
            return null;
        }
        var result = new PathData ();
        int subpath_count = (int) from.subpaths.length ();
        for (int s = 0; s < subpath_count; s++) {
            unowned SubPath sa = from.subpaths.nth_data (s);
            unowned SubPath sb = to.subpaths.nth_data (s);
            if (sa.vertices.length () != sb.vertices.length () || sa.closed != sb.closed) {
                return null;
            }
            var sub = new SubPath ();
            sub.closed = sa.closed;
            int vertex_count = (int) sa.vertices.length ();
            for (int v = 0; v < vertex_count; v++) {
                unowned PathVertex pa = sa.vertices.nth_data (v);
                unowned PathVertex pb = sb.vertices.nth_data (v);
                sub.vertices.append (new PathVertex (
                    lerp (pa.x, pb.x, p), lerp (pa.y, pb.y, p),
                    lerp (pa.in_x, pb.in_x, p), lerp (pa.in_y, pb.in_y, p),
                    lerp (pa.out_x, pb.out_x, p), lerp (pa.out_y, pb.out_y, p)));
            }
            result.subpaths.append (sub);
        }
        return result;
    }
}

/** A parsed shape item: geometry, paint, group, or modifier (fields unused per type stay null). */
public class ShapeItem {
    public string ty = "";
    public string name = "";

    public Prop? position = null;
    public Prop? size = null;
    public Prop? roundness = null;
    public Prop? outer_radius = null;
    public Prop? inner_radius = null;
    public Prop? point_count = null;
    public Prop? star_rotation = null;
    public Prop? star_type = null;
    public PathProp? path = null;

    public Prop? color = null;
    public Prop? opacity = null;
    public Prop? stroke_width = null;
    public int line_cap = 0;
    public int line_join = 0;
    public double miter_limit = 4.0;
    public int fill_rule = 0;
    public Prop? dash_offset = null;
    public GLib.List<Prop> dashes;

    public Prop? grad_start = null;
    public Prop? grad_end = null;
    public int grad_type = 1;
    public double grad_count = 0;
    public Prop? grad_stops = null;
    public Prop? grad_highlight = null;

    public GLib.List<ShapeItem> items;
    public Prop? g_anchor = null;
    public Prop? g_position = null;
    public Prop? g_scale = null;
    public Prop? g_rotation = null;
    public Prop? g_opacity = null;
    public Prop? g_skew = null;
    public Prop? g_skew_axis = null;

    public Prop? trim_start = null;
    public Prop? trim_end = null;
    public Prop? trim_offset = null;
    public int trim_mode = 1;

    public ShapeItem () {
        items = new GLib.List<ShapeItem> ();
        dashes = new GLib.List<Prop> ();
    }

    public bool is_group () {
        return ty == "gr";
    }

    public bool is_geometry () {
        return ty == "rc" || ty == "el" || ty == "sh" || ty == "sr";
    }

    public bool is_paint () {
        return ty == "fl" || ty == "st" || ty == "gf" || ty == "gs";
    }
}

public class Mask {
    public PathProp? path = null;
    public Prop? opacity = null;
    public int mode = 0;
    public bool inverted = false;
}

public class Layer {
    public int index = 0;
    public int type = 0;
    public string name = "";
    public int parent = 0;

    public Prop? anchor = null;
    public Prop? position = null;
    public Prop? scale = null;
    public Prop? rotation = null;
    public Prop? opacity = null;
    public Prop? skew = null;
    public Prop? skew_axis = null;

    public double in_point = 0;
    public double out_point = 0;
    public double start_time = 0;
    public double time_stretch = 1;

    public bool hidden = false;
    public string ref_id = "";
    public double solid_w = 0;
    public double solid_h = 0;
    public double[] solid_color;

    public GLib.List<ShapeItem> shapes;
    public GLib.List<Mask> masks;

    /** 0 none, 1 alpha, 2 inverted alpha, 3 luma, 4 inverted luma. */
    public int matte_type = 0;
    public bool matte_source = false;
    public int blend_mode = 0;

    public Layer () {
        shapes = new GLib.List<ShapeItem> ();
        masks = new GLib.List<Mask> ();
        solid_color = new double[4];
        solid_color[3] = 1.0;
    }
}

public class Comp {
    public string id = "";
    public double width = 0;
    public double height = 0;
    public GLib.List<Layer> layers;

    public Comp () {
        layers = new GLib.List<Layer> ();
    }
}

/** A parsed `.tgs`: root comp, asset comps, timing, and cheap validation budgets. */
public class Animation {
    public string name = "";
    public string version = "";
    public double width = 0;
    public double height = 0;
    public double framerate = 0;
    public double in_point = 0;
    public double out_point = 0;
    public Comp root;
    public GLib.List<Comp> assets;
    public uint64 content_hash = 0;
    public int layer_count = 0;
    public int shape_count = 0;
    public int depth = 0;

    public Animation () {
        root = new Comp ();
        assets = new GLib.List<Comp> ();
    }

    public double duration {
        get {
            return framerate > 0 ? (out_point - in_point) / framerate : 0;
        }
    }

    public int frame_count {
        get {
            double frames = out_point - in_point;
            return frames > 0 ? (int) Math.floor (frames + 0.5) : 0;
        }
    }

    public unowned Comp? comp (string id) {
        foreach (unowned Comp asset in assets) {
            if (asset.id == id) {
                return asset;
            }
        }
        return null;
    }

    public void count_limits () {
        layer_count = 0;
        shape_count = 0;
        count_comp (root);
        foreach (unowned Comp asset in assets) {
            count_comp (asset);
        }
    }

    private void count_comp (Comp comp) {
        foreach (unowned Layer layer in comp.layers) {
            layer_count++;
            foreach (unowned ShapeItem item in layer.shapes) {
                count_item (item);
            }
        }
    }

    private void count_item (ShapeItem item) {
        shape_count++;
        foreach (unowned ShapeItem child in item.items) {
            count_item (child);
        }
    }
}

}
