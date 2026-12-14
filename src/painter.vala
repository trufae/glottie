/* Path construction and flattening (beziers -> polylines), stroking,
 * dashing and trim paths. Everything returns device-space polylines that the
 * Rasterizer can consume. */

namespace Glottie {

public class Painter {
    private const double kappa = 0.5522847498307936;

    /** Distance from a point to the chord p0-p3, used as the flatness test. */
    private static double distance_to_line (double px, double py, double x0, double y0, double x3, double y3) {
        double dx = x3 - x0;
        double dy = y3 - y0;
        double len2 = dx * dx + dy * dy;
        if (len2 < 1e-12) {
            double ex = px - x0;
            double ey = py - y0;
            return Math.sqrt (ex * ex + ey * ey);
        }
        double cross = (px - x0) * dy - (py - y0) * dx;
        return Math.fabs (cross) / Math.sqrt (len2);
    }

    private static void flatten_cubic (
        double x0, double y0, double x1, double y1, double x2, double y2, double x3, double y3,
        double tolerance, DblBuf out_polys, int depth
    ) {
        if (depth >= 16) {
            out_polys.add2 (x3, y3);
            return;
        }
        double d1 = distance_to_line (x1, y1, x0, y0, x3, y3);
        double d2 = distance_to_line (x2, y2, x0, y0, x3, y3);
        if (d1 <= tolerance && d2 <= tolerance) {
            out_polys.add2 (x3, y3);
            return;
        }
        double x01 = (x0 + x1) * 0.5;
        double y01 = (y0 + y1) * 0.5;
        double x12 = (x1 + x2) * 0.5;
        double y12 = (y1 + y2) * 0.5;
        double x23 = (x2 + x3) * 0.5;
        double y23 = (y2 + y3) * 0.5;
        double xa = (x01 + x12) * 0.5;
        double ya = (y01 + y12) * 0.5;
        double xb = (x12 + x23) * 0.5;
        double yb = (y12 + y23) * 0.5;
        double xm = (xa + xb) * 0.5;
        double ym = (ya + yb) * 0.5;
        flatten_cubic (x0, y0, x01, y01, xa, ya, xm, ym, tolerance, out_polys, depth + 1);
        flatten_cubic (xm, ym, xb, yb, x23, y23, x3, y3, tolerance, out_polys, depth + 1);
    }

    private static void add_cubic (
        DblBuf out_polys, double x0, double y0, double x1, double y1, double x2, double y2, double x3, double y3,
        double tolerance
    ) {
        flatten_cubic (x0, y0, x1, y1, x2, y2, x3, y3, tolerance, out_polys, 0);
    }

    /** Flatten a Lottie path through `mat` into device-space polylines. */
    public static void flatten_path (PathData data, Matrix mat, double tolerance, PolySet out_polys) {
        double device_tolerance = tolerance / (mat.max_scale () > 1e-6 ? mat.max_scale () : 1.0);
        foreach (unowned SubPath sub in data.subpaths) {
            if (sub.vertices.length () == 0) {
                continue;
            }
            var poly = new Poly ();
            poly.closed = sub.closed;
            unowned PathVertex first_vertex = sub.vertices.nth_data (0);
            double fx;
            double fy;
            mat.apply (first_vertex.x, first_vertex.y, out fx, out fy);
            poly.points.add2 (fx, fy);
            int count = (int) sub.vertices.length ();
            for (int i = 1; i < count; i++) {
                unowned PathVertex a = sub.vertices.nth_data (i - 1);
                unowned PathVertex b = sub.vertices.nth_data (i);
                double x0;
                double y0;
                double x1;
                double y1;
                double x2;
                double y2;
                double x3;
                double y3;
                mat.apply (a.x, a.y, out x0, out y0);
                mat.apply (a.out_x, a.out_y, out x1, out y1);
                mat.apply (b.in_x, b.in_y, out x2, out y2);
                mat.apply (b.x, b.y, out x3, out y3);
                if ((x0 == x1 && y0 == y1) && (x2 == x3 && y2 == y3)) {
                    poly.points.add2 (x3, y3);
                } else {
                    add_cubic (poly.points, x0, y0, x1, y1, x2, y2, x3, y3, device_tolerance);
                }
            }
            if (sub.closed && count > 1) {
                unowned PathVertex a = sub.vertices.nth_data (count - 1);
                unowned PathVertex b = sub.vertices.nth_data (0);
                double x0;
                double y0;
                double x1;
                double y1;
                double x2;
                double y2;
                double x3;
                double y3;
                mat.apply (a.x, a.y, out x0, out y0);
                mat.apply (a.out_x, a.out_y, out x1, out y1);
                mat.apply (b.in_x, b.in_y, out x2, out y2);
                mat.apply (b.x, b.y, out x3, out y3);
                add_cubic (poly.points, x0, y0, x1, y1, x2, y2, x3, y3, device_tolerance);
                // drop the duplicated closing point, `closed` closes the ring
                if (poly.count > 1) {
                    double lx = poly.points.last_x ();
                    double ly = poly.points.last_y ();
                    if (Math.fabs (lx - poly.points.x (0)) < 1e-9 && Math.fabs (ly - poly.points.y (0)) < 1e-9) {
                        poly.points.truncate (poly.points.length - 2);
                    }
                }
            }
            if (poly.count >= 2) {
                out_polys.polys.append (poly);
            }
        }
    }

    /** Rounded rectangle; roundness 0 gives four corners. */
    public static void flatten_rect (
        double cx, double cy, double w, double h, double roundness, Matrix mat, double tolerance, PolySet out_polys
    ) {
        double hw = w * 0.5;
        double hh = h * 0.5;
        double r = roundness;
        if (r > hw) {
            r = hw;
        }
        if (r > hh) {
            r = hh;
        }
        if (r < 0) {
            r = 0;
        }
        var poly = new Poly ();
        poly.closed = true;
        if (tolerance < 0.01) {
            tolerance = 0.01;
        }
        double k = r * kappa;
        var pts = new DblBuf ();
        // start at the top-left after the corner, clockwise
        pts.add2 (-hw + r, -hh);
        pts.add2 (hw - r, -hh);
        if (r > 0) {
            add_cubic (pts, hw - r, -hh, hw - r + k, -hh, hw, -hh + r - k, hw, -hh + r, tolerance);
        }
        if (r > 0) {
            pts.add2 (hw, hh - r);
            add_cubic (pts, hw, hh - r, hw, hh - r + k, hw - r + k, hh, hw - r, hh, tolerance);
            pts.add2 (-hw + r, hh);
            add_cubic (pts, -hw + r, hh, -hw + r - k, hh, -hw, hh - r + k, -hw, hh - r, tolerance);
            pts.add2 (-hw, -hh + r);
            add_cubic (pts, -hw, -hh + r, -hw, -hh + r - k, -hw + r - k, -hh, -hw + r, -hh, tolerance);
        } else {
            pts.add2 (hw, hh);
            pts.add2 (-hw, hh);
        }
        for (int i = 0; i < pts.length; i += 2) {
            double lx = pts.get (i);
            double ly = pts.get (i + 1);
            if (poly.count > 0) {
                if (Math.fabs (lx - poly.points.last_x ()) < 1e-9
                    && Math.fabs (ly - poly.points.last_y ()) < 1e-9) {
                    continue;
                }
            }
            double x;
            double y;
            mat.apply (cx + lx, cy + ly, out x, out y);
            poly.points.add2 (x, y);
        }
        if (poly.count > 2
            && Math.fabs (poly.points.x (0) - poly.points.last_x ()) < 1e-9
            && Math.fabs (poly.points.y (0) - poly.points.last_y ()) < 1e-9) {
            poly.points.truncate (poly.points.length - 2);
        }
        out_polys.polys.append (poly);
    }

    public static void flatten_ellipse (
        double cx, double cy, double w, double h, Matrix mat, double tolerance, PolySet out_polys
    ) {
        double rx = Math.fabs (w) * 0.5;
        double ry = Math.fabs (h) * 0.5;
        if (rx <= 0 || ry <= 0) {
            return;
        }
        double kx = rx * kappa;
        double ky = ry * kappa;
        var local = new DblBuf ();
        local.add2 (rx, 0);
        add_cubic (local, rx, 0, rx, ky, kx, ry, 0, ry, tolerance);
        add_cubic (local, 0, ry, -kx, ry, -rx, ky, -rx, 0, tolerance);
        add_cubic (local, -rx, 0, -rx, -ky, -kx, -ry, 0, -ry, tolerance);
        add_cubic (local, 0, -ry, kx, -ry, rx, -ky, rx, 0, tolerance);
        var poly = new Poly ();
        poly.closed = true;
        for (int i = 0; i < local.length; i += 2) {
            double x;
            double y;
            mat.apply (cx + local.get (i), cy + local.get (i + 1), out x, out y);
            poly.points.add2 (x, y);
        }
        out_polys.polys.append (poly);
    }

    /** Star or polygon (`star` false) as Lottie's polystar. */
    public static void flatten_star (
        double cx, double cy, double point_count, double rotation, double outer_radius, double inner_radius,
        bool star, Matrix mat, PolySet out_polys
    ) {
        int points = (int) Math.floor (point_count);
        if (points < 2) {
            return;
        }
        var poly = new Poly ();
        poly.closed = true;
        double step = Math.PI * 2.0 / (star ? points * 2 : points);
        double angle = -Math.PI * 0.5 + rotation * Math.PI / 180.0;
        for (int i = 0; i < (star ? points * 2 : points); i++) {
            double radius = (star && (i & 1) == 1) ? inner_radius : outer_radius;
            double x;
            double y;
            mat.apply (cx + Math.cos (angle) * radius, cy + Math.sin (angle) * radius, out x, out y);
            poly.points.add2 (x, y);
            angle += step;
        }
        out_polys.polys.append (poly);
    }

    /** Stroke a polyline set: per-segment quads plus joins and caps. */
    public static void stroke (
        PolySet input, double width, LineCap cap, LineJoin join, double miter_limit, PolySet out_polys
    ) {
        double half = width * 0.5;
        if (half <= 0) {
            return;
        }
        foreach (unowned Poly poly in input.polys) {
            int count = poly.count;
            if (count < 2) {
                continue;
            }
            // Skip repeated points, they break the normal computation.
            var pts = new DblBuf ();
            for (int i = 0; i < count; i++) {
                double x = poly.points.x (i);
                double y = poly.points.y (i);
                if (pts.length >= 2) {
                    double dx = x - pts.last_x ();
                    double dy = y - pts.last_y ();
                    if (dx * dx + dy * dy < 1e-12) {
                        continue;
                    }
                }
                pts.add2 (x, y);
            }
            int n = pts.length / 2;
            if (n < 2) {
                continue;
            }
            for (int i = 0; i < n - 1; i++) {
                double x0 = pts.x (i);
                double y0 = pts.y (i);
                double x1 = pts.x (i + 1);
                double y1 = pts.y (i + 1);
                double dx = x1 - x0;
                double dy = y1 - y0;
                double len = Math.sqrt (dx * dx + dy * dy);
                if (len < 1e-9) {
                    continue;
                }
                double nx = -dy / len * half;
                double ny = dx / len * half;
                var quad = new Poly ();
                quad.closed = true;
                quad.points.add2 (x0 + nx, y0 + ny);
                quad.points.add2 (x1 + nx, y1 + ny);
                quad.points.add2 (x1 - nx, y1 - ny);
                quad.points.add2 (x0 - nx, y0 - ny);
                out_polys.polys.append (quad);
            }
            // joins
            int join_start = poly.closed ? 1 : 1;
            int join_end = poly.closed ? n : n - 1;
            for (int i = join_start; i < join_end; i++) {
                int prev = i - 1;
                int next = (i + 1) % n;
                double ax = pts.x (i) - pts.x (prev);
                double ay = pts.y (i) - pts.y (prev);
                double bx = pts.x (next) - pts.x (i);
                double by = pts.y (next) - pts.y (i);
                add_join (pts, i, ax, ay, bx, by, half, join, miter_limit, out_polys);
            }
            if (poly.closed) {
                // closing join
                double ax = pts.x (0) - pts.x (n - 1);
                double ay = pts.y (0) - pts.y (n - 1);
                double bx = pts.x (1) - pts.x (0);
                double by = pts.y (1) - pts.y (0);
                add_join (pts, 0, ax, ay, bx, by, half, join, miter_limit, out_polys);
            } else {
                add_cap (pts, 0, cap, half, out_polys, true);
                add_cap (pts, n - 1, cap, half, out_polys, false);
            }
        }
    }

    private static void add_join (
        DblBuf pts, int index, double ax, double ay, double bx, double by,
        double half, LineJoin join, double miter_limit, PolySet out_polys
    ) {
        double la = Math.sqrt (ax * ax + ay * ay);
        double lb = Math.sqrt (bx * bx + by * by);
        if (la < 1e-9 || lb < 1e-9) {
            return;
        }
        double uax = ax / la;
        double uay = ay / la;
        double ubx = bx / lb;
        double uby = by / lb;
        double cross = uax * uby - uay * ubx;
        double dot = uax * ubx + uay * uby;
        if (Math.fabs (cross) < 1e-9 && dot > 0) {
            return;  // straight continuation
        }
        double px = pts.x (index);
        double py = pts.y (index);
        switch (join) {
        case LineJoin.ROUND:
        {
            double nax = -uay * half;
            double nay = uax * half;
            double nbx = -uby * half;
            double nby = ubx * half;
            double start = Math.atan2 (nay, nax);
            double end = Math.atan2 (nby, nbx);
            double delta = end - start;
            while (delta > Math.PI) {
                delta -= Math.PI * 2;
            }
            while (delta < -Math.PI) {
                delta += Math.PI * 2;
            }
            int segments = (int) Math.ceil (Math.fabs (delta) / (Math.PI / 12));
            if (segments < 1) {
                segments = 1;
            }
            var tri = new Poly ();
            tri.closed = true;
            tri.points.add2 (px, py);
            for (int i = 0; i <= segments; i++) {
                double t = start + delta * i / segments;
                tri.points.add2 (px + Math.cos (t) * half, py + Math.sin (t) * half);
            }
            out_polys.polys.append (tri);
            break;
        }
        case LineJoin.BEVEL:
        {
            var tri = new Poly ();
            tri.closed = true;
            tri.points.add2 (px, py);
            tri.points.add2 (px - uay * half, py + uax * half);
            tri.points.add2 (px - uby * half, py + ubx * half);
            out_polys.polys.append (tri);
            break;
        }
        default:
        {
            double nx = uax + ubx;
            double ny = uay + uby;
            double nlen = Math.sqrt (nx * nx + ny * ny);
            if (nlen < 1e-6) {
                return;
            }
            nx /= nlen;
            ny /= nlen;
            double cos_half = nx * (-uay) + ny * uax;
            if (Math.fabs (cos_half) < 1e-6) {
                return;
            }
            double miter = half / Math.fabs (cos_half);
            if (miter > half * miter_limit) {
                var tri = new Poly ();
                tri.closed = true;
                tri.points.add2 (px, py);
                tri.points.add2 (px - uay * half, py + uax * half);
                tri.points.add2 (px - uby * half, py + ubx * half);
                out_polys.polys.append (tri);
                break;
            }
            double mx = px + nx * miter;
            double my = py + ny * miter;
            var quad = new Poly ();
            quad.closed = true;
            quad.points.add2 (px, py);
            quad.points.add2 (px - uay * half, py + uax * half);
            quad.points.add2 (mx, my);
            quad.points.add2 (px - uby * half, py + ubx * half);
            out_polys.polys.append (quad);
            break;
        }
        }
    }

    private static void add_cap (DblBuf pts, int index, LineCap cap, double half, PolySet out_polys, bool is_start) {
        if (cap == LineCap.BUTT) {
            return;
        }
        int other = is_start ? 1 : index - 1;
        double x = pts.x (index);
        double y = pts.y (index);
        double dx = x - pts.x (other);
        double dy = y - pts.y (other);
        double len = Math.sqrt (dx * dx + dy * dy);
        if (len < 1e-9) {
            return;
        }
        dx /= len;
        dy /= len;
        if (cap == LineCap.SQUARE) {
            double sx = dx * half;
            double sy = dy * half;
            double nx = -dy * half;
            double ny = dx * half;
            var quad = new Poly ();
            quad.closed = true;
            quad.points.add2 (x + nx, y + ny);
            quad.points.add2 (x + nx + sx, y + ny + sy);
            quad.points.add2 (x - nx + sx, y - ny + sy);
            quad.points.add2 (x - nx, y - ny);
            out_polys.polys.append (quad);
            return;
        }
        double angle0 = Math.atan2 (dy, dx);
        var fan = new Poly ();
        fan.closed = true;
        fan.points.add2 (x, y);
        for (int i = 0; i <= 12; i++) {
            double t = angle0 + Math.PI * 0.5 + Math.PI * i / 12;
            fan.points.add2 (x + Math.cos (t) * half, y + Math.sin (t) * half);
        }
        out_polys.polys.append (fan);
    }

    /** Cut each polyline down to [start, end] of its arc length, `offset` rotates the window. */
    public static void trim (PolySet input, double start, double end, double offset, PolySet out_polys) {
        if (start < 0) {
            start = 0;
        }
        if (end > 1) {
            end = 1;
        }
        if (end <= start) {
            return;
        }
        foreach (unowned Poly poly in input.polys) {
            var lengths = new double[poly.count];
            double total = 0;
            for (int i = 1; i < poly.count; i++) {
                double dx = poly.points.x (i) - poly.points.x (i - 1);
                double dy = poly.points.y (i) - poly.points.y (i - 1);
                total += Math.sqrt (dx * dx + dy * dy);
                lengths[i] = total;
            }
            if (poly.closed && poly.count > 1) {
                double dx = poly.points.x (0) - poly.points.x (poly.count - 1);
                double dy = poly.points.y (0) - poly.points.y (poly.count - 1);
                total += Math.sqrt (dx * dx + dy * dy);
            }
            if (total <= 1e-9) {
                continue;
            }
            double from = (start + offset) * total;
            double to = (end + offset) * total;
            from = from - Math.floor (from / total) * total;
            to = to - Math.floor (to / total) * total;
            if (to <= from) {
                to += total;
            }
            sample_range (poly, from, to, out_polys);
        }
    }

    private static void sample_range (Poly poly, double from, double to, PolySet out_polys) {
        var result = new Poly ();
        result.closed = false;
        int count = poly.count;
        int segments = poly.closed ? count : count - 1;
        double cursor = 0;
        double need_from = from;
        double need_to = to;
        for (int i = 0; i < segments; i++) {
            int j = (i + 1) % count;
            double x0 = poly.points.x (i);
            double y0 = poly.points.y (i);
            double x1 = poly.points.x (j);
            double y1 = poly.points.y (j);
            double dx = x1 - x0;
            double dy = y1 - y0;
            double len = Math.sqrt (dx * dx + dy * dy);
            if (len < 1e-12) {
                continue;
            }
            double seg_start = cursor;
            double seg_end = cursor + len;
            cursor = seg_end;
            if (seg_end < need_from) {
                continue;
            }
            if (seg_start > need_to) {
                break;
            }
            double t0 = clamp01 ((need_from - seg_start) / len);
            double t1 = clamp01 ((need_to - seg_start) / len);
            if (result.count == 0) {
                result.points.add2 (x0 + dx * t0, y0 + dy * t0);
            }
            if (t1 < 1.0) {
                result.points.add2 (x0 + dx * t1, y0 + dy * t1);
                break;
            }
            result.points.add2 (x1, y1);
        }
        if (result.count >= 2) {
            out_polys.polys.append (result);
        }
    }
}

}
