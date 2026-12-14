using Glottie;

int failures = 0;

void check (bool condition, string what) {
    if (!condition) {
        stderr.printf ("FAIL %s\n", what);
        failures++;
    }
}

void pixel (FrameBuffer fb, int x, int y, out double r, out double g, out double b, out double a) {
    uint32 p = fb.pixels[y * fb.width + x];
    a = ((p >> 24) & 0xFF) / 255.0;
    r = a > 0 ? ((p >> 16) & 0xFF) / 255.0 / a : 0;
    g = a > 0 ? ((p >> 8) & 0xFF) / 255.0 / a : 0;
    b = a > 0 ? (p & 0xFF) / 255.0 / a : 0;
}

void check_color (FrameBuffer fb, int x, int y, double er, double eg, double eb, double ea, string what) {
    double r;
    double g;
    double b;
    double a;
    pixel (fb, x, y, out r, out g, out b, out a);
    bool ok = Math.fabs (r - er) < 0.02 && Math.fabs (g - eg) < 0.02 && Math.fabs (b - eb) < 0.02
        && Math.fabs (a - ea) < 0.02;
    if (!ok) {
        stderr.printf ("FAIL %s at %d,%d: got %.3f %.3f %.3f a=%.3f want %.3f %.3f %.3f a=%.3f\n",
            what, x, y, r, g, b, a, er, eg, eb, ea);
        failures++;
    }
}

Animation load (string name) throws GlottieError {
    return Lottie.from_file ("fixtures/" + name);
}

int main () {
    // flat fill
    var square = load ("square.tgs");
    var renderer = new Renderer (square, 512);
    var fb = renderer.render (0);
    check_color (fb, 256, 256, 1, 0, 0, 1, "square centre");
    check_color (fb, 10, 10, 0, 0, 0, 0, "square corner clear");
    check_color (fb, 256, 100, 1, 0, 0, 1, "square upper area");
    double r;
    double g;
    double b;
    double a;
    pixel (fb, 55, 256, out r, out g, out b, out a);
    check (a < 0.02, "square left of edge is clear");
    pixel (fb, 56, 256, out r, out g, out b, out a);
    check (a > 0.9, "square first covered column is opaque");

    // stroke
    var ring = load ("circle-stroke.tgs");
    fb = new Renderer (ring, 512).render (0);
    check_color (fb, 256, 256, 0, 0, 0, 0, "ring hole");
    check_color (fb, 256, 106, 0, 0, 1, 1, "ring stroke top");
    check_color (fb, 256, 136, 0, 0, 0, 0, "ring inside stroke");
    check_color (fb, 256, 76, 0, 0, 0, 0, "ring outside stroke");

    // gradient
    var gradient = load ("gradient.tgs");
    fb = new Renderer (gradient, 512).render (0);
    pixel (fb, 8, 256, out r, out g, out b, out a);
    check (a > 0.95 && r > 0.9 && b < 0.1, "gradient left is red");
    pixel (fb, 504, 256, out r, out g, out b, out a);
    check (a > 0.95 && b > 0.9 && r < 0.1, "gradient right is blue");
    pixel (fb, 256, 256, out r, out g, out b, out a);
    check (r > 0.4 && r < 0.6 && b > 0.4 && b < 0.6, "gradient middle is a blend");

    // precomp, 50% scale about the comp centre
    var precomp = load ("precomp.tgs");
    fb = new Renderer (precomp, 512).render (0);
    check_color (fb, 256, 256, 0, 1, 0, 1, "precomp centre");
    check_color (fb, 256, 156, 0, 1, 0, 1, "precomp inside scaled rect");
    check_color (fb, 256, 60, 0, 0, 0, 0, "precomp outside scaled rect");

    // keyframed position
    var animated = load ("animated.tgs");
    var mover = new Renderer (animated, 512);
    fb = mover.render (0);
    check_color (fb, 100, 256, 1, 0.5, 0, 1, "animated frame 0");
    fb = mover.render (29);
    check_color (fb, 400, 256, 1, 0.5, 0, 1, "animated last frame");
    check_color (fb, 100, 256, 0, 0, 0, 0, "animated frame 0 empty at end");

    // bezier path straight from Lottie JSON (tangents are vertex-relative)
    var circle = load ("path-circle.tgs");
    fb = new Renderer (circle, 512).render (0);
    check_color (fb, 256, 256, 0, 0.8, 0.2, 1, "path circle centre");
    check_color (fb, 256, 100, 0, 0, 0, 0, "path circle outside");

    // layer masks
    var masked_add = load ("masked-add.tgs");
    fb = new Renderer (masked_add, 512).render (0);
    check_color (fb, 256, 256, 1, 0, 0, 1, "mask add inside");
    check_color (fb, 256, 130, 0, 0, 0, 0, "mask add outside");
    var masked_sub = load ("masked-sub.tgs");
    fb = new Renderer (masked_sub, 512).render (0);
    check_color (fb, 256, 256, 0, 0, 0, 0, "mask subtract hole");
    check_color (fb, 256, 130, 0, 0, 1, 1, "mask subtract keeps the rest");

    // empty animation renders fully transparent
    var hello = load ("hello.tgs");
    fb = new Renderer (hello, 64).render (0);
    check_color (fb, 32, 32, 0, 0, 0, 0, "empty animation");

    // PNG writer produces a valid header
    var png = Png.encode_rgba (fb.to_rgba (), fb.width, fb.height);
    check (png.length > 60, "png length");
    check (png[0] == 0x89 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G', "png signature");

    if (failures == 0) {
        stdout.printf ("test_render: ok\n");
        return 0;
    }
    return 1;
}
