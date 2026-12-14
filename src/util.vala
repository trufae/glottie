/* Small allocation-light containers and 2D geometry shared by the parser,
 * the rasterizer and the renderer. GLib only, no Gee, no C++. */

namespace Glottie {

/** Growable double buffer; the workhorse for flattened polylines and spans. */
public class DblBuf {
    private double* data = null;
    private int len = 0;
    private int cap = 0;

    public int length {
        get { return len; }
    }

    ~DblBuf () {
        GLib.free (data);
    }

    private void reserve (int extra) {
        int want = len + extra;
        if (want <= cap) {
            return;
        }
        int next = cap < 16 ? 16 : cap;
        while (next < want) {
            next *= 2;
        }
        data = (double*) GLib.realloc (data, (size_t) next * sizeof (double));
        cap = next;
    }

    public void add (double v) {
        if (len == cap) {
            reserve (1);
        }
        data[len++] = v;
    }

    public void add2 (double x, double y) {
        if (len + 2 > cap) {
            reserve (2);
        }
        data[len++] = x;
        data[len++] = y;
    }

    public double get (int i) {
        return data[i];
    }

    public void set (int i, double v) {
        data[i] = v;
    }

    public double x (int i) {
        return data[i * 2];
    }

    public double y (int i) {
        return data[i * 2 + 1];
    }

    public void clear () {
        len = 0;
    }

    public void truncate (int keep) {
        if (keep < len) {
            len = keep;
        }
    }

    public void append (DblBuf other) {
        int n = other.length;
        if (n == 0) {
            return;
        }
        reserve (n);
        Memory.copy (data + len, other.data, (size_t) n * sizeof (double));
        len += n;
    }

    public double[] to_array () {
        var a = new double[len];
        for (int i = 0; i < len; i++) {
            a[i] = data[i];
        }
        return a;
    }

    public unowned double* ptr () {
        return data;
    }

    public double last_x () {
        return data[len - 2];
    }

    public double last_y () {
        return data[len - 1];
    }
}

/** Growable int buffer (subpath ranges, spans, indices). */
public class IntBuf {
    private int* data = null;
    private int len = 0;
    private int cap = 0;

    public int length {
        get { return len; }
    }

    ~IntBuf () {
        GLib.free (data);
    }

    public void add (int v) {
        if (len == cap) {
            int next = cap < 16 ? 16 : cap * 2;
            data = (int*) GLib.realloc (data, (size_t) next * sizeof (int));
            cap = next;
        }
        data[len++] = v;
    }

    public int get (int i) {
        return data[i];
    }

    public void set (int i, int v) {
        data[i] = v;
    }

    public void clear () {
        len = 0;
    }

    public int[] to_array () {
        var a = new int[len];
        for (int i = 0; i < len; i++) {
            a[i] = data[i];
        }
        return a;
    }

    public unowned int* ptr () {
        return data;
    }
}

/** Affine matrix laid out like Cairo/CoreGraphics: [a c e; b d f]. */
public struct Matrix {
    public double a;
    public double b;
    public double c;
    public double d;
    public double e;
    public double f;

    public Matrix (double a, double b, double c, double d, double e, double f) {
        this.a = a;
        this.b = b;
        this.c = c;
        this.d = d;
        this.e = e;
        this.f = f;
    }

    public static Matrix identity () {
        return Matrix (1, 0, 0, 1, 0, 0);
    }

    public static Matrix translation (double x, double y) {
        return Matrix (1, 0, 0, 1, x, y);
    }

    public static Matrix scaling (double sx, double sy) {
        return Matrix (sx, 0, 0, sy, 0, 0);
    }

    public static Matrix rotation (double degrees) {
        double r = degrees * Math.PI / 180.0;
        double cs = Math.cos (r);
        double sn = Math.sin (r);
        return Matrix (cs, sn, -sn, cs, 0, 0);
    }

    /** this * other, i.e. apply `other` first. */
    public Matrix mul (Matrix o) {
        return Matrix (
            a * o.a + c * o.b,
            b * o.a + d * o.b,
            a * o.c + c * o.d,
            b * o.c + d * o.d,
            a * o.e + c * o.f + e,
            b * o.e + d * o.f + f);
    }

    /** Translate-then-scale-then-rotate about `anchor`, the Lottie transform order. */
    public Matrix lottie (double px, double py, double sx, double sy, double rot, double ax, double ay, double skew) {
        Matrix m = this.mul (Matrix.translation (px, py));
        if (rot != 0.0) {
            m = m.mul (Matrix.rotation (rot));
        }
        if (skew != 0.0) {
            double k = skew * Math.PI / 180.0;
            m = m.mul (Matrix (1, 0, -Math.tan (k), 1, 0, 0));
        }
        if (sx != 1.0 || sy != 1.0) {
            m = m.mul (Matrix.scaling (sx, sy));
        }
        if (ax != 0.0 || ay != 0.0) {
            m = m.mul (Matrix.translation (-ax, -ay));
        }
        return m;
    }

    public void apply (double x, double y, out double ox, out double oy) {
        ox = a * x + c * y + e;
        oy = b * x + d * y + f;
    }

    public bool invert (out Matrix out_matrix) {
        double det = a * d - b * c;
        if (Math.fabs (det) < 1e-12) {
            out_matrix = Matrix.identity ();
            return false;
        }
        double inv = 1.0 / det;
        out_matrix = Matrix (
            d * inv, -b * inv, -c * inv, a * inv,
            (c * f - d * e) * inv, (b * e - a * f) * inv);
        return true;
    }

    public double max_scale () {
        double sx = Math.sqrt (a * a + b * b);
        double sy = Math.sqrt (c * c + d * d);
        return sx > sy ? sx : sy;
    }
}

/** Axis-aligned rectangle in device pixels; empty when `w` or `h` is <= 0. */
public struct Rect {
    public double x;
    public double y;
    public double w;
    public double h;

    public Rect (double x, double y, double w, double h) {
        this.x = x;
        this.y = y;
        this.w = w;
        this.h = h;
    }

    public static Rect empty () {
        return Rect (0, 0, 0, 0);
    }

    public static Rect whole (int width, int height) {
        return Rect (0, 0, width, height);
    }

    public bool is_empty () {
        return w <= 0 || h <= 0;
    }

    public double right () {
        return x + w;
    }

    public double bottom () {
        return y + h;
    }

    public Rect intersect (Rect o) {
        double x0 = x > o.x ? x : o.x;
        double y0 = y > o.y ? y : o.y;
        double x1 = right () < o.right () ? right () : o.right ();
        double y1 = bottom () < o.bottom () ? bottom () : o.bottom ();
        return Rect (x0, y0, x1 - x0, y1 - y0);
    }

    public Rect unite (Rect o) {
        if (is_empty ()) {
            return o;
        }
        if (o.is_empty ()) {
            return this;
        }
        double x0 = x < o.x ? x : o.x;
        double y0 = y < o.y ? y : o.y;
        double x1 = right () > o.right () ? right () : o.right ();
        double y1 = bottom () > o.bottom () ? bottom () : o.bottom ();
        return Rect (x0, y0, x1 - x0, y1 - y0);
    }

    public Rect offset (double dx, double dy) {
        return Rect (x + dx, y + dy, w, h);
    }

    public Rect inflate (double d) {
        return Rect (x - d, y - d, w + 2 * d, h + 2 * d);
    }
}

/** Clamp helpers used all over the renderer. */
public double clamp01 (double v) {
    return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v);
}

public double lerp (double a, double b, double t) {
    return a + (b - a) * t;
}

public int iround (double v) {
    return (int) Math.floor (v + 0.5);
}

}
