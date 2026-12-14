/* Composition: comps, layer transforms and parenting, shape groups with
 * fill/stroke/gradient paint, masks and track mattes, composited into a
 * premultiplied ARGB frame buffer. */

namespace Glottie {

public class Renderer {
    public Animation animation;
    public int side;

    private Rasterizer raster;
    private FrameBuffer target;
    /** Reused coverage buffer for subtracting masks, allocated on first use. */
    private Rasterizer? maskSubtract = null;

    public Renderer (Animation animation, int side = 512) {
        this.animation = animation;
        this.side = side < 1 ? 1 : side;
        raster = new Rasterizer (this.side, this.side);
        target = new FrameBuffer (this.side, this.side);
    }

    ~Renderer () {
    }

    /** Scale + centre the animation canvas on the square output. */
    public Matrix base_matrix () {
        double w = animation.width > 0 ? animation.width : 1;
        double h = animation.height > 0 ? animation.height : 1;
        double largest = w > h ? w : h;
        double scale = side / largest;
        double ox = (side - w * scale) * 0.5;
        double oy = (side - h * scale) * 0.5;
        return Matrix.translation (ox, oy).mul (Matrix.scaling (scale, scale));
    }

    /** Renders the frame at `frame` (Lottie time, in frames) into a fresh buffer. */
    public FrameBuffer render (double frame) {
        target.clear ();
        raster.clear ();
        render_comp (animation.root, base_matrix (), 1.0, frame, Rect.whole (side, side), target);
        return target;
    }

    public void render_into (FrameBuffer buffer, double frame) {
        buffer.clear ();
        raster.clear ();
        render_comp (animation.root, base_matrix (), 1.0, frame, Rect.whole (buffer.width, buffer.height), buffer);
    }

    private void render_comp (Comp comp, Matrix parent, double opacity, double frame, Rect clip, FrameBuffer fb) {
        unowned GLib.List<Layer> layers = comp.layers;
        // Lottie lists layers front to back; paint them back to front.
        int count = (int) layers.length ();
        for (int i = count - 1; i >= 0; i--) {
            unowned Layer layer = layers.nth_data (i);
            if (layer.matte_source) {
                continue;
            }
            if (frame < layer.in_point || frame >= layer.out_point) {
                continue;
            }
            if (layer.hidden) {
                continue;
            }
            draw_layer (comp, layer, parent, opacity, frame, clip, fb);
        }
    }

    private void draw_layer (
        Comp comp, Layer layer, Matrix parent, double parent_opacity, double frame, Rect clip, FrameBuffer fb
    ) {
        Matrix mat = parent.mul (ancestors (comp, layer, frame, 0)).mul (transform (layer, frame));
        double opacity = parent_opacity * prop_scalar (layer.opacity, frame, 100) / 100.0;
        if (opacity <= 0.0) {
            return;
        }
        bool needs_offscreen = layer.masks.length () > 0 || layer.matte_type != 0;
        FrameBuffer destination = fb;
        FrameBuffer? temp = null;
        if (needs_offscreen) {
            temp = new FrameBuffer (fb.width, fb.height);
            destination = temp;
        }

        switch (layer.type) {
        case 0:  // precomp
        {
            unowned Comp? nested = animation.comp (layer.ref_id);
            if (nested == null) {
                break;
            }
            Rect nested_clip = clip;
            if (nested.width > 0 && nested.height > 0) {
                var bounds = transformed_bounds (0, 0, nested.width, nested.height, mat).intersect (clip);
                if (bounds.is_empty ()) {
                    break;
                }
                nested_clip = bounds;
            }
            render_comp (nested, mat, opacity, frame, nested_clip, destination);
            break;
        }
        case 1:  // solid
        {
            draw_solid (layer, mat, opacity, frame, clip, destination);
            break;
        }
        case 3:  // null
            break;
        case 4:  // shape
        {
            unowned GLib.List<ShapeItem> items = layer.shapes;
            if (items.length () > 0) {
                draw_items (items, mat, opacity, frame, clip, destination);
            }
            break;
        }
        default:
            break;
        }

        if (layer.matte_type != 0) {
            var matte = find_matte (comp, layer, frame);
            if (matte != null) {
                apply_matte (matte, destination, frame, clip);
            }
        }
        if (layer.masks.length () > 0) {
            apply_masks (layer, mat, frame, clip, destination);
        }
        if (temp != null) {
            composite (temp, fb, clip);
        }
    }

    /** The layer directly above `layer` that feeds its track matte. */
    private unowned Layer? find_matte (Comp comp, Layer layer, double frame) {
        int count = (int) comp.layers.length ();
        for (int i = 0; i < count; i++) {
            unowned Layer candidate = comp.layers.nth_data (i);
            if (!candidate.matte_source) {
                continue;
            }
            // the matte source sits immediately above its consumer
            unowned Layer? consumer = comp.layers.nth_data (i + 1);
            if (consumer == layer) {
                return candidate;
            }
        }
        return null;
    }

    private void apply_matte (Layer matte, FrameBuffer destination, double frame, Rect clip) {
        var buffer = new FrameBuffer (destination.width, destination.height);
        render_comp_single (buffer, matte, frame, clip);
        bool luma = matte.matte_type == 3 || matte.matte_type == 4;
        bool inverted = matte.matte_type == 2 || matte.matte_type == 4;
        for (int i = 0; i < destination.width * destination.height; i++) {
            uint32 mp = buffer.pixels[i];
            double ma = ((mp >> 24) & 0xFF) / 255.0;
            double factor;
            if (luma) {
                double r = ((mp >> 16) & 0xFF) / 255.0;
                double g = ((mp >> 8) & 0xFF) / 255.0;
                double b = (mp & 0xFF) / 255.0;
                factor = (0.2126 * r + 0.7152 * g + 0.0722 * b);
            } else {
                factor = ma;
            }
            if (inverted) {
                factor = 1.0 - factor;
            }
            factor = clamp01 (factor);
            uint32 p = destination.pixels[i];
            if (factor <= 0.0) {
                destination.pixels[i] = 0;
                continue;
            }
            if (factor >= 1.0) {
                continue;
            }
            uint32 a = (uint32) iround (((p >> 24) & 0xFF) * factor);
            uint32 r = (uint32) iround (((p >> 16) & 0xFF) * factor);
            uint32 g = (uint32) iround (((p >> 8) & 0xFF) * factor);
            uint32 b = (uint32) iround ((p & 0xFF) * factor);
            destination.pixels[i] = (a << 24) | (r << 16) | (g << 8) | b;
        }
    }

    private void render_comp_single (FrameBuffer fb, Layer layer, double frame, Rect clip) {
        Matrix mat = base_matrix ().mul (ancestors (animation.root, layer, frame, 0)).mul (transform (layer, frame));
        if (layer.type == 4) {
            draw_items (layer.shapes, mat, 1.0, frame, clip, fb);
        } else if (layer.type == 1) {
            draw_solid (layer, mat, 1.0, frame, clip, fb);
        } else if (layer.type == 0) {
            unowned Comp? nested = animation.comp (layer.ref_id);
            if (nested != null) {
                render_comp (nested, mat, 1.0, frame, clip, fb);
            }
        }
    }

    /** Mask paths live in layer space, so they go through the layer matrix. */
    private void apply_masks (Layer layer, Matrix mat, double frame, Rect clip, FrameBuffer destination) {
        raster.clear ();
        bool any = false;
        bool has_additive = false;
        Rasterizer? subtract = null;
        if (maskSubtract != null) {
            maskSubtract.clear ();
        }
        foreach (unowned Mask mask in layer.masks) {
            PathData? path = mask.path != null ? mask.path.evaluate (frame) : null;
            if (path == null || mask.mode == 0) {
                continue;
            }
            var polys = new PolySet ();
            Painter.flatten_path (path, mat, 0.2, polys);
            bool is_subtract = mask.mode == 2 || mask.mode == 5;
            if (!is_subtract) {
                has_additive = true;
            }
            Rasterizer target = raster;
            if (is_subtract) {
                if (maskSubtract == null) {
                    maskSubtract = new Rasterizer (side, side);
                }
                subtract = maskSubtract;
                target = maskSubtract;
            }
            foreach (unowned Poly poly in polys.polys) {
                poly.closed = true;
                target.add_poly (poly, FillRule.NON_ZERO);
                any = true;
            }
        }
        if (!any) {
            return;
        }
        // Only subtractive masks mean "everything except": additive masks define the region.
        raster.apply_masks (destination, clip, subtract, has_additive ? 0.0 : 1.0);
    }

    private void composite (FrameBuffer source, FrameBuffer destination, Rect clip) {
        int x0 = (int) Math.floor (clip.x);
        int x1 = (int) Math.ceil (clip.right ());
        int y0 = (int) Math.floor (clip.y);
        int y1 = (int) Math.ceil (clip.bottom ());
        if (x0 < 0) {
            x0 = 0;
        }
        if (y0 < 0) {
            y0 = 0;
        }
        if (x1 > destination.width) {
            x1 = destination.width;
        }
        if (y1 > destination.height) {
            y1 = destination.height;
        }
        for (int y = y0; y < y1; y++) {
            int rowbase = y * destination.width;
            for (int x = x0; x < x1; x++) {
                uint32 p = source.pixels[rowbase + x];
                if ((p >> 24) == 0) {
                    continue;
                }
                double a = ((p >> 24) & 0xFF) / 255.0;
                double r = ((p >> 16) & 0xFF) / 255.0 / a;
                double g = ((p >> 8) & 0xFF) / 255.0 / a;
                double b = (p & 0xFF) / 255.0 / a;
                destination.blend (rowbase + x, r, g, b, a);
            }
        }
    }

    // ---- layer transform helpers -------------------------------------------------

    private Matrix ancestors (Comp comp, Layer layer, double frame, int depth) {
        if (depth > 32 || layer.parent == 0) {
            return Matrix.identity ();
        }
        unowned Layer? parent_layer = find_layer (comp, layer.parent);
        if (parent_layer == null) {
            return Matrix.identity ();
        }
        return ancestors (comp, parent_layer, frame, depth + 1).mul (transform (parent_layer, frame));
    }

    private unowned Layer? find_layer (Comp comp, int index) {
        foreach (unowned Layer candidate in comp.layers) {
            if (candidate.index == index) {
                return candidate;
            }
        }
        return null;
    }

    private Matrix transform (Layer layer, double frame) {
        double ax = prop_component (layer.anchor, frame, 0, 0.0);
        double ay = prop_component (layer.anchor, frame, 1, 0.0);
        double px = prop_component (layer.position, frame, 0, 0.0);
        double py = prop_component (layer.position, frame, 1, 0.0);
        if (layer.position != null && layer.position.value.length < 2 && !layer.position.animated) {
            // single-component position is unusual but harmless
        }
        double sx = prop_component (layer.scale, frame, 0, 100.0) / 100.0;
        double sy = prop_component (layer.scale, frame, 1, 100.0) / 100.0;
        double rotation = prop_scalar (layer.rotation, frame, 0);
        double skew = prop_scalar (layer.skew, frame, 0);
        return Matrix.identity ().lottie (px, py, sx, sy, rotation, ax, ay, skew);
    }

    private void draw_solid (Layer layer, Matrix mat, double opacity, double frame, Rect clip, FrameBuffer fb) {
        var polys = new PolySet ();
        Matrix m = mat.mul (Matrix.translation (layer.solid_w * 0.5, layer.solid_h * 0.5));
        Painter.flatten_rect (0, 0, layer.solid_w, layer.solid_h, 0, m, 0.2, polys);
        var paint = new Paint ();
        paint.r = layer.solid_color.length > 0 ? layer.solid_color[0] : 0;
        paint.g = layer.solid_color.length > 1 ? layer.solid_color[1] : 0;
        paint.b = layer.solid_color.length > 2 ? layer.solid_color[2] : 0;
        paint.a = layer.solid_color.length > 3 ? layer.solid_color[3] : 1;
        raster.clear ();
        foreach (unowned Poly poly in polys.polys) {
            raster.add_poly (poly, FillRule.NON_ZERO);
        }
        raster.paint (fb, paint, opacity, clip);
        raster.clear ();
    }

    // ---- shape items -------------------------------------------------------------

    /** A group's own transform, parsed from the `tr` item that belongs to it. */
    private Matrix group_transform (ShapeItem group, Matrix mat, double frame) {
        return mat.lottie (
            prop_component (group.g_position, frame, 0, 0), prop_component (group.g_position, frame, 1, 0),
            prop_component (group.g_scale, frame, 0, 100) / 100.0, prop_component (group.g_scale, frame, 1, 100) / 100.0,
            prop_scalar (group.g_rotation, frame, 0),
            prop_component (group.g_anchor, frame, 0, 0), prop_component (group.g_anchor, frame, 1, 0),
            prop_scalar (group.g_skew, frame, 0));
    }

    private void draw_items (
        GLib.List<ShapeItem> items, Matrix mat, double opacity, double frame, Rect clip, FrameBuffer fb
    ) {
        bool has_paint = false;
        foreach (unowned ShapeItem item in items) {
            if (item.is_paint ()) {
                has_paint = true;
                break;
            }
        }

        if (has_paint) {
            var geometry = new PolySet ();
            collect_geometry (items, mat, frame, geometry, 0);
            apply_trim (items, geometry, frame);
            foreach (unowned ShapeItem item in items) {
                if (!item.is_paint ()) {
                    continue;
                }
                if (geometry.is_empty ()) {
                    break;
                }
                paint_item (item, geometry, frame, opacity, clip, fb, mat);
            }
        }

        // Groups that carry their own paint are drawn independently.
        foreach (unowned ShapeItem item in items) {
            if (item.ty != "gr" || !has_own_paint (item)) {
                continue;
            }
            draw_items (
                item.items, group_transform (item, mat, frame),
                opacity * prop_scalar (item.g_opacity, frame, 100) / 100.0, frame, clip, fb);
        }
    }

    private bool has_own_paint (ShapeItem group) {
        foreach (unowned ShapeItem child in group.items) {
            if (child.is_paint ()) {
                return true;
            }
        }
        return false;
    }

    private void collect_geometry (GLib.List<ShapeItem> items, Matrix mat, double frame, PolySet sink, int depth) {
        if (depth > 24) {
            return;
        }
        foreach (unowned ShapeItem item in items) {
            if (item.is_geometry ()) {
                add_geometry (item, mat, frame, sink);
            } else if (item.ty == "gr" && !has_own_paint (item)) {
                collect_geometry (item.items, group_transform (item, mat, frame), frame, sink, depth + 1);
            }
        }
    }

    private void add_geometry (ShapeItem item, Matrix mat, double frame, PolySet sink) {
        switch (item.ty) {
        case "rc":
        {
            double cx = prop_component (item.position, frame, 0, 0);
            double cy = prop_component (item.position, frame, 1, 0);
            double w = prop_component (item.size, frame, 0, 0);
            double h = prop_component (item.size, frame, 1, 0);
            double r = prop_scalar (item.roundness, frame, 0);
            Painter.flatten_rect (cx, cy, w, h, r, mat, 0.2, sink);
            break;
        }
        case "el":
        {
            double cx = prop_component (item.position, frame, 0, 0);
            double cy = prop_component (item.position, frame, 1, 0);
            double w = prop_component (item.size, frame, 0, 0);
            double h = prop_component (item.size, frame, 1, 0);
            Painter.flatten_ellipse (cx, cy, w, h, mat, 0.2, sink);
            break;
        }
        case "sh":
        {
            if (item.path == null) {
                return;
            }
            PathData? path = item.path.evaluate (frame);
            if (path != null) {
                Painter.flatten_path (path, mat, 0.2, sink);
            }
            break;
        }
        case "sr":
        {
            double cx = prop_component (item.position, frame, 0, 0);
            double cy = prop_component (item.position, frame, 1, 0);
            double points = prop_scalar (item.point_count, frame, 5);
            double outer = prop_scalar (item.outer_radius, frame, 0);
            double inner = prop_scalar (item.inner_radius, frame, outer * 0.5);
            double rotation = prop_scalar (item.star_rotation, frame, 0);
            bool star = prop_scalar (item.star_type, frame, 1) >= 1;
            Painter.flatten_star (cx, cy, points, rotation, outer, inner, star, mat, sink);
            break;
        }
        default:
            break;
        }
    }

    private void apply_trim (GLib.List<ShapeItem> items, PolySet geometry, double frame) {
        foreach (unowned ShapeItem item in items) {
            if (item.ty != "tm") {
                continue;
            }
            double start = prop_scalar (item.trim_start, frame, 0) / 100.0;
            double end = prop_scalar (item.trim_end, frame, 100) / 100.0;
            double offset = prop_scalar (item.trim_offset, frame, 0) / 360.0;
            if (start <= 0.0 && end >= 1.0 && offset == 0.0) {
                continue;
            }
            var trimmed = new PolySet ();
            Painter.trim (geometry, start, end, offset, trimmed);
            geometry.polys = (owned) trimmed.polys;
        }
    }

    private void paint_item (
        ShapeItem item, PolySet geometry, double frame, double opacity, Rect clip, FrameBuffer fb, Matrix mat
    ) {
        var paint = new Paint ();
        bool is_stroke = item.ty == "st" || item.ty == "gs";
        paint.a = 1.0;
        double item_opacity = prop_scalar (item.opacity, frame, 100) / 100.0;
        if (item.ty == "fl" || item.ty == "st") {
            double[] color = eval (item.color, frame, 4);
            paint.r = color.length > 0 ? color[0] : 0;
            paint.g = color.length > 1 ? color[1] : 0;
            paint.b = color.length > 2 ? color[2] : 0;
            paint.a = color.length > 3 ? color[3] : 1;
        } else {
            if (!build_gradient (item, frame, mat, paint)) {
                return;
            }
        }
        PolySet target_polys = geometry;
        if (is_stroke) {
            double width = prop_scalar (item.stroke_width, frame, 1);
            if (width <= 0) {
                return;
            }
            var stroked = new PolySet ();
            double scale = mat.max_scale ();
            Painter.stroke (
                geometry, width * (scale > 1e-6 ? scale : 1.0),
                (LineCap) clamp_int (item.line_cap, 0, 2),
                (LineJoin) clamp_int (item.line_join, 0, 2),
                item.miter_limit, stroked);
            target_polys = stroked;
        } else {
            // fills close open subpaths implicitly
            foreach (unowned Poly poly in target_polys.polys) {
                poly.closed = true;
            }
        }
        FillRule rule = item.fill_rule == 1 ? FillRule.EVEN_ODD : FillRule.NON_ZERO;
        raster.clear ();
        foreach (unowned Poly poly in target_polys.polys) {
            raster.add_poly (poly, rule);
        }
        raster.paint (fb, paint, opacity * item_opacity, clip);
        raster.clear ();
    }

    private bool build_gradient (ShapeItem item, double frame, Matrix mat, Paint paint) {
        double[] stops = eval (item.grad_stops, frame, 8);
        if (stops.length < 8) {
            return false;
        }
        int stride = stops.length % 4 == 0 ? 4 : 4;
        int count = stops.length / stride;
        var packed = new double[count * 4];
        for (int i = 0; i < count; i++) {
            packed[i * 4] = clamp01 (stops[i * stride]);
            packed[i * 4 + 1] = clamp01 (stops[i * stride + 1]);
            packed[i * 4 + 2] = clamp01 (stops[i * stride + 2]);
            packed[i * 4 + 3] = clamp01 (stops[i * stride + 3]);
        }
        sort_stops (packed, count);
        paint.stops = packed;
        paint.kind = item.grad_type == 2 ? Paint.Kind.RADIAL : Paint.Kind.LINEAR;
        double[] start = eval (item.grad_start, frame, 2);
        double[] end = eval (item.grad_end, frame, 2);
        paint.x0 = start.length > 0 ? start[0] : 0;
        paint.y0 = start.length > 1 ? start[1] : 0;
        paint.x1 = end.length > 0 ? end[0] : 0;
        paint.y1 = end.length > 1 ? end[1] : 0;
        Matrix inverse;
        if (!mat.invert (out inverse)) {
            return false;
        }
        paint.inverse = inverse;
        return true;
    }

    private static void sort_stops (double[] stops, int count) {
        for (int i = 1; i < count; i++) {
            double o = stops[i * 4];
            double r = stops[i * 4 + 1];
            double g = stops[i * 4 + 2];
            double b = stops[i * 4 + 3];
            int j = i - 1;
            while (j >= 0 && stops[j * 4] > o) {
                stops[(j + 1) * 4] = stops[j * 4];
                stops[(j + 1) * 4 + 1] = stops[j * 4 + 1];
                stops[(j + 1) * 4 + 2] = stops[j * 4 + 2];
                stops[(j + 1) * 4 + 3] = stops[j * 4 + 3];
                j--;
            }
            stops[(j + 1) * 4] = o;
            stops[(j + 1) * 4 + 1] = r;
            stops[(j + 1) * 4 + 2] = g;
            stops[(j + 1) * 4 + 3] = b;
        }
    }

    // ---- property helpers --------------------------------------------------------

    private static double[] eval (Prop? prop, double frame, int dims) {
        if (prop == null) {
            return new double[0];
        }
        double[] values;
        prop.evaluate (frame, out values);
        if (values.length == 0 && prop.value.length > 0) {
            return prop.value;
        }
        return values;
    }

    private static double prop_scalar (Prop? prop, double frame, double fallback) {
        if (prop == null) {
            return fallback;
        }
        double[] values = eval (prop, frame, 1);
        return values.length > 0 ? values[0] : fallback;
    }

    private static double prop_component (Prop? prop, double frame, int index, double fallback) {
        if (prop == null) {
            return fallback;
        }
        double[] values = eval (prop, frame, 2);
        return values.length > index ? values[index] : fallback;
    }

    private static int clamp_int (int v, int lo, int hi) {
        return v < lo ? lo : (v > hi ? hi : v);
    }

    /** Axis-aligned bounds of a rectangle after `mat`. */
    private static Rect transformed_bounds (double x, double y, double w, double h, Matrix mat) {
        double x0;
        double y0;
        double x1;
        double y1;
        mat.apply (x, y, out x0, out y0);
        mat.apply (x + w, y + h, out x1, out y1);
        double minx = x0 < x1 ? x0 : x1;
        double maxx = x0 < x1 ? x1 : x0;
        double miny = y0 < y1 ? y0 : y1;
        double maxy = y0 < y1 ? y1 : y0;
        double bx;
        double by;
        mat.apply (x + w, y, out bx, out by);
        if (bx < minx) {
            minx = bx;
        }
        if (bx > maxx) {
            maxx = bx;
        }
        if (by < miny) {
            miny = by;
        }
        if (by > maxy) {
            maxy = by;
        }
        mat.apply (x, y + h, out bx, out by);
        if (bx < minx) {
            minx = bx;
        }
        if (bx > maxx) {
            maxx = bx;
        }
        if (by < miny) {
            miny = by;
        }
        if (by > maxy) {
            maxy = by;
        }
        return Rect (minx, miny, maxx - minx, maxy - miny);
    }
}

/** Convenience: parse a `.tgs` and render frames at a fixed size. */
public class Sticker {
    public Animation animation;

    public Sticker (Animation animation) {
        this.animation = animation;
    }

    public static Sticker? load (string path, LottieLimits? limits = null) throws GlottieError {
        var anim = Lottie.from_file (path, limits);
        return anim == null ? null : new Sticker (anim);
    }

    public FrameBuffer render (double frame, int side) {
        var r = new Renderer (animation, side);
        return r.render (frame);
    }
}

}
