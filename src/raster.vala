/* Software rasterizer: flattened polylines -> coverage -> blended pixels.
 * 16 vertical subsamples per pixel row and exact horizontal span coverage,
 * which is plenty for 512 px stickers and costs nothing on a modern CPU. */

namespace Glottie {

public enum FillRule {
    NON_ZERO,
    EVEN_ODD
}

public enum LineCap {
    BUTT,
    ROUND,
    SQUARE
}

public enum LineJoin {
    MITER,
    ROUND,
    BEVEL
}

/** A flattened subpath in device space. */
public class Poly {
    public DblBuf points;
    public bool closed = false;

    public Poly () {
        points = new DblBuf ();
    }

    public int count {
        get { return points.length / 2; }
    }
}

public class PolySet {
    public GLib.List<Poly> polys;

    public PolySet () {
        polys = new GLib.List<Poly> ();
    }

    public bool is_empty () {
        return polys.length () == 0;
    }

    public void clear () {
        polys = new GLib.List<Poly> ();
    }
}

/** Solid colour or gradient, in layer coordinates for gradients. */
public class Paint {
    public enum Kind {
        SOLID,
        LINEAR,
        RADIAL
    }

    public Kind kind = Kind.SOLID;
    public double r = 0;
    public double g = 0;
    public double b = 0;
    public double a = 1;

    /** Gradient geometry in the shape's own space. */
    public double x0 = 0;
    public double y0 = 0;
    public double x1 = 0;
    public double y1 = 0;
    /** Flat stop list: offset, r, g, b, offset, r, g, b, ... sorted by offset. */
    public double[] stops = new double[0];
    /** Device -> shape space, for gradient sampling. */
    public Matrix inverse = Matrix.identity ();

    public void color_at (double device_x, double device_y, out double out_r, out double out_g, out double out_b) {
        if (kind == Paint.Kind.SOLID || stops.length < 8) {
            out_r = r;
            out_g = g;
            out_b = b;
            return;
        }
        double lx;
        double ly;
        inverse.apply (device_x, device_y, out lx, out ly);
        double t;
        if (kind == Paint.Kind.LINEAR) {
            double dx = x1 - x0;
            double dy = y1 - y0;
            double len2 = dx * dx + dy * dy;
            t = len2 > 1e-9 ? ((lx - x0) * dx + (ly - y0) * dy) / len2 : 0.0;
        } else {
            double dx = lx - x0;
            double dy = ly - y0;
            double radius = Math.sqrt ((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
            t = radius > 1e-9 ? Math.sqrt (dx * dx + dy * dy) / radius : 0.0;
        }
        t = clamp01 (t);
        // stops are sorted; find the surrounding pair
        int stop_count = stops.length / 4;
        double first_off = stops[0];
        if (t <= first_off) {
            out_r = stops[1];
            out_g = stops[2];
            out_b = stops[3];
            return;
        }
        for (int i = 1; i < stop_count; i++) {
            double off = stops[i * 4];
            if (t > off) {
                continue;
            }
            double prev = stops[(i - 1) * 4];
            double span = off - prev;
            double f = span > 1e-9 ? (t - prev) / span : 0.0;
            out_r = lerp (stops[(i - 1) * 4 + 1], stops[i * 4 + 1], f);
            out_g = lerp (stops[(i - 1) * 4 + 2], stops[i * 4 + 2], f);
            out_b = lerp (stops[(i - 1) * 4 + 3], stops[i * 4 + 3], f);
            return;
        }
        int last = (stop_count - 1) * 4;
        out_r = stops[last + 1];
        out_g = stops[last + 2];
        out_b = stops[last + 3];
    }
}

/** Premultiplied ARGB pixels, one word per pixel, `AARRGGBB` in the word. */
public class FrameBuffer {
    public int width;
    public int height;
    public uint32* pixels;

    public FrameBuffer (int width, int height) {
        this.width = width < 1 ? 1 : width;
        this.height = height < 1 ? 1 : height;
        pixels = (uint32*) GLib.malloc0 ((size_t) this.width * (size_t) this.height * sizeof (uint32));
    }

    ~FrameBuffer () {
        GLib.free (pixels);
    }

    public void clear () {
        for (int i = 0; i < width * height; i++) {
            pixels[i] = 0;
        }
    }

    public int index (int x, int y) {
        return y * width + x;
    }

    public void blend (int index, double r, double g, double b, double a) {
        if (a <= 0.0) {
            return;
        }
        if (a > 1.0) {
            a = 1.0;
        }
        uint32 dst = pixels[index];
        double da = ((dst >> 24) & 0xFF) / 255.0;
        if (da <= 0.0 && a < 1.0) {
            // Cheap path: nothing underneath, store premultiplied straight.
            uint32 out_a = (uint32) iround (a * 255.0);
            uint32 out_r = (uint32) iround (a * 255.0 * r);
            uint32 out_g = (uint32) iround (a * 255.0 * g);
            uint32 out_b = (uint32) iround (a * 255.0 * b);
            pixels[index] = (out_a << 24) | (out_r << 16) | (out_g << 8) | out_b;
            return;
        }
        double inv = 1.0 - a;
        double dr = ((dst >> 16) & 0xFF) / 255.0;
        double dg = ((dst >> 8) & 0xFF) / 255.0;
        double db = (dst & 0xFF) / 255.0;
        double out_a_f = a + da * inv;
        double out_r_f = r * a + dr * inv;
        double out_g_f = g * a + dg * inv;
        double out_b_f = b * a + db * inv;
        uint32 out_a = (uint32) iround (out_a_f * 255.0);
        uint32 out_r = (uint32) iround (out_r_f * 255.0);
        uint32 out_g = (uint32) iround (out_g_f * 255.0);
        uint32 out_b = (uint32) iround (out_b_f * 255.0);
        pixels[index] = (out_a << 24) | (out_r << 16) | (out_g << 8) | out_b;
    }

    /** Straight (un-premultiplied) RGBA bytes, row-major, top-down. */
    public uint8[] to_rgba () {
        var out = new uint8[width * height * 4];
        for (int i = 0; i < width * height; i++) {
            uint32 p = pixels[i];
            double a = ((p >> 24) & 0xFF) / 255.0;
            double r = 0;
            double g = 0;
            double b = 0;
            if (a > 0.0) {
                r = clamp01 (((p >> 16) & 0xFF) / 255.0 / a);
                g = clamp01 (((p >> 8) & 0xFF) / 255.0 / a);
                b = clamp01 ((p & 0xFF) / 255.0 / a);
            }
            out[i * 4] = (uint8) iround (r * 255.0);
            out[i * 4 + 1] = (uint8) iround (g * 255.0);
            out[i * 4 + 2] = (uint8) iround (b * 255.0);
            out[i * 4 + 3] = (uint8) iround (a * 255.0);
        }
        return out;
    }

    /** Straight ARGB word per pixel, the layout the Swift host caches. */
    public uint32[] to_argb_words () {
        var out = new uint32[width * height];
        for (int i = 0; i < width * height; i++) {
            out[i] = pixels[i];
        }
        return out;
    }
}

public class Rasterizer {
    private const int subsamples = 16;

    public int width;
    public int height;

    private float* coverage;
    private int min_row;
    private int max_row;
    private int min_col;
    private int max_col;

    private DblBuf crossings = new DblBuf ();
    private IntBuf directions = new IntBuf ();

    public Rasterizer (int width, int height) {
        this.width = width < 1 ? 1 : width;
        this.height = height < 1 ? 1 : height;
        coverage = (float*) GLib.malloc0 ((size_t) this.width * (size_t) this.height * sizeof (float));
        reset_bounds ();
    }

    ~Rasterizer () {
        GLib.free (coverage);
    }

    private void reset_bounds () {
        min_row = height;
        max_row = -1;
        min_col = width;
        max_col = -1;
    }

    public void clear () {
        if (max_row < min_row) {
            reset_bounds ();
            return;
        }
        int rows = max_row - min_row + 1;
        int cols = max_col - min_col + 1;
        if (cols < width / 2) {
            for (int y = min_row; y <= max_row; y++) {
                int rowbase = y * width;
                for (int x = min_col; x <= max_col; x++) {
                    coverage[rowbase + x] = 0;
                }
            }
        } else {
            int start = min_row * width;
            int end = start + rows * width;
            for (int i = start; i < end; i++) {
                coverage[i] = 0;
            }
        }
        reset_bounds ();
    }

    /** Coverage at a pixel, clamped to the buffer. */
    public double coverage_at (int x, int y) {
        if (x < 0 || y < 0 || x >= width || y >= height) {
            return 0.0;
        }
        return coverage[y * width + x];
    }

    private DblBuf edges = new DblBuf ();
    private IntBuf edge_dir = new IntBuf ();

    public void add_poly (Poly poly, FillRule rule) {
        int n = poly.count;
        if (n < 2) {
            return;
        }
        edges.clear ();
        edge_dir.clear ();
        double top = 0;
        double bottom = 0;
        bool first = true;
        for (int i = 0; i < n; i++) {
            int j = i + 1;
            if (j == n) {
                if (!poly.closed) {
                    break;
                }
                j = 0;
            }
            double x0 = poly.points.x (i);
            double y0 = poly.points.y (i);
            double x1 = poly.points.x (j);
            double y1 = poly.points.y (j);
            if (y0 == y1) {
                continue;
            }
            edges.add2 (x0, y0);
            edges.add2 (x1, y1);
            edge_dir.add (y1 > y0 ? 1 : -1);
            double lo = y0 < y1 ? y0 : y1;
            double hi = y0 < y1 ? y1 : y0;
            if (first) {
                top = lo;
                bottom = hi;
                first = false;
            } else {
                if (lo < top) {
                    top = lo;
                }
                if (hi > bottom) {
                    bottom = hi;
                }
            }
        }
        int edge_count = edge_dir.length;
        if (edge_count == 0) {
            return;
        }
        int row_start = (int) Math.floor (top);
        int row_end = (int) Math.ceil (bottom);
        if (row_start < 0) {
            row_start = 0;
        }
        if (row_end > height) {
            row_end = height;
        }
        double step = 1.0 / subsamples;
        for (int row = row_start; row < row_end; row++) {
            for (int sub = 0; sub < subsamples; sub++) {
                double sy = row + (sub + 0.5) * step;
                crossings.clear ();
                directions.clear ();
                for (int e = 0; e < edge_count; e++) {
                    double y0 = edges.get (e * 4 + 1);
                    double y1 = edges.get (e * 4 + 3);
                    double lo = y0 < y1 ? y0 : y1;
                    double hi = y0 < y1 ? y1 : y0;
                    if (sy < lo || sy >= hi) {
                        continue;
                    }
                    double x0 = edges.get (e * 4);
                    double x1 = edges.get (e * 4 + 2);
                    double t = (sy - y0) / (y1 - y0);
                    crossings.add (x0 + t * (x1 - x0));
                    directions.add (edge_dir.get (e));
                }
                if (crossings.length < 2) {
                    continue;
                }
                sort_crossings ();
                int winding = 0;
                bool inside = false;
                double span_start = 0;
                for (int c = 0; c < crossings.length; c++) {
                    double x = crossings.get (c);
                    int dir = directions.get (c);
                    if (rule == FillRule.NON_ZERO) {
                        int before = winding;
                        winding += dir;
                        bool was_inside = before != 0;
                        bool is_inside = winding != 0;
                        if (is_inside && !was_inside) {
                            span_start = x;
                            inside = true;
                        } else if (was_inside && !is_inside && inside) {
                            add_span (row, span_start, x, step);
                            inside = false;
                        }
                    } else {
                        winding += dir;
                        if (!inside) {
                            span_start = x;
                            inside = true;
                        } else {
                            add_span (row, span_start, x, step);
                            inside = false;
                        }
                    }
                }
            }
        }
    }

    private void sort_crossings () {
        int n = crossings.length;
        for (int i = 1; i < n; i++) {
            double x = crossings.get (i);
            int d = directions.get (i);
            int j = i - 1;
            while (j >= 0 && crossings.get (j) > x) {
                crossings.set (j + 1, crossings.get (j));
                directions.set (j + 1, directions.get (j));
                j--;
            }
            crossings.set (j + 1, x);
            directions.set (j + 1, d);
        }
    }

    private void add_span (int row, double x0, double x1, double weight) {
        if (x1 <= x0) {
            return;
        }
        double a = x0 < 0 ? 0 : x0;
        double b = x1 > width ? width : x1;
        if (b <= a) {
            return;
        }
        if (row < min_row) {
            min_row = row;
        }
        if (row > max_row) {
            max_row = row;
        }
        int i0 = (int) Math.floor (a);
        int i1 = (int) Math.floor (b);
        if (i0 >= width) {
            return;
        }
        if (i0 < min_col) {
            min_col = i0;
        }
        int rowbase = row * width;
        if (i0 == i1) {
            coverage[rowbase + i0] += (float) ((b - a) * weight);
            if (i1 > max_col) {
                max_col = i1;
            }
            return;
        }
        if (i1 > max_col) {
            max_col = i1 < width ? i1 : width - 1;
        }
        coverage[rowbase + i0] += (float) ((i0 + 1 - a) * weight);
        int last = i1 < width ? i1 : width;
        for (int x = i0 + 1; x < last; x++) {
            coverage[rowbase + x] += (float) weight;
        }
        if (i1 < width) {
            coverage[rowbase + i1] += (float) ((b - i1) * weight);
        }
    }

    /** Composite the accumulated coverage with `paint` inside `clip`. */
    public void paint (FrameBuffer target, Paint paint, double opacity, Rect clip) {
        if (max_row < min_row) {
            return;
        }
        int x0 = min_col < 0 ? 0 : min_col;
        int x1 = max_col + 1 > width ? width : max_col + 1;
        int y0 = (int) Math.floor (clip.y);
        int y1 = (int) Math.ceil (clip.bottom ());
        if (y0 < min_row) {
            y0 = min_row;
        }
        if (y1 > max_row + 1) {
            y1 = max_row + 1;
        }
        if (y0 < 0) {
            y0 = 0;
        }
        if (y1 > height) {
            y1 = height;
        }
        double clip_x0 = clip.x;
        double clip_x1 = clip.right ();
        for (int y = y0; y < y1; y++) {
            int rowbase = y * width;
            double py = y + 0.5;
            for (int x = x0; x < x1; x++) {
                float cov = coverage[rowbase + x];
                if (cov <= 0.0) {
                    continue;
                }
                double px = x + 0.5;
                if (px < clip_x0 || px > clip_x1) {
                    continue;
                }
                double alpha = cov * opacity;
                if (alpha <= 0.0) {
                    continue;
                }
                if (alpha > 1.0) {
                    alpha = 1.0;
                }
                double r;
                double g;
                double b;
                paint.color_at (px, py, out r, out g, out b);
                target.blend (rowbase + x, r, g, b, alpha * paint.a);
            }
        }
    }

    /**
     * Multiply the pixels of `target` by mask coverage (0..1) inside `clip`.
     * `subtract` (optional) is another coverage buffer taken away from this one.
     */
    public void apply_masks (FrameBuffer target, Rect clip, Rasterizer? subtract = null, double baseline = 0.0) {
        if (baseline <= 0.0 && max_row < min_row && (subtract == null || subtract.max_row < subtract.min_row)) {
            return;
        }
        // Everything inside the clip is touched: outside the mask bbox the coverage is 0.
        int y0 = (int) Math.floor (clip.y);
        int y1 = (int) Math.ceil (clip.bottom ());
        int x0 = (int) Math.floor (clip.x);
        int x1 = (int) Math.ceil (clip.right ());
        if (y0 < 0) {
            y0 = 0;
        }
        if (x0 < 0) {
            x0 = 0;
        }
        if (y1 > height) {
            y1 = height;
        }
        if (x1 > width) {
            x1 = width;
        }
        for (int y = y0; y < y1; y++) {
            int rowbase = y * width;
            for (int x = x0; x < x1; x++) {
                double alpha = baseline + coverage_at (x, y);
                if (subtract != null) {
                    alpha -= subtract.coverage_at (x, y);
                }
                if (alpha >= 1.0) {
                    continue;
                }
                if (alpha <= 0.0) {
                    target.pixels[rowbase + x] = 0;
                    continue;
                }
                uint32 p = target.pixels[rowbase + x];
                uint32 a = (uint32) iround (((p >> 24) & 0xFF) * alpha);
                uint32 r = (uint32) iround (((p >> 16) & 0xFF) * alpha);
                uint32 g = (uint32) iround (((p >> 8) & 0xFF) * alpha);
                uint32 b = (uint32) iround ((p & 0xFF) * alpha);
                target.pixels[rowbase + x] = (a << 24) | (r << 16) | (g << 8) | b;
            }
        }
    }
}

}
