/* Command line front end: info, render one frame, render a frame sequence. */

using Glottie;

int usage () {
    stderr.printf ("""
glottie — standalone Lottie/.tgs renderer

usage:
  glottie info <file.tgs>
  glottie render <file.tgs> [-o out.png] [-s 512] [-f 0] [--raw out.rgba]
  glottie frames <file.tgs> [-o DIR] [-s 256] [-n 0] [--fps 30]
  glottie probe <file.tgs> [-s 512] [-f 0] -x X -y Y

options:
  -f, --frame N     frame number (float allowed), default 0
  -s, --size N      square output size in pixels, default 512
  -n, --count N     number of frames for `frames`, 0 = whole animation
  --start-frame N   first frame for `frames`
  --fps N           playback rate used to pick frames, 0 = native
  --raw PATH        also write straight RGBA bytes
  --permissive      lift the sticker size/layer budgets
""");
    return 2;
}

string? arg_value (string[] args, ref int i, string short_name, string long_name) {
    string a = args[i];
    if (a == short_name || a == long_name) {
        if (i + 1 >= args.length) {
            return null;
        }
        return args[++i];
    }
    string prefix = long_name + "=";
    if (a.has_prefix (prefix)) {
        return a.substring (prefix.length);
    }
    return null;
}

bool has_flag (string[] args, string short_name, string long_name) {
    foreach (unowned string a in args) {
        if (a == short_name || a == long_name) {
            return true;
        }
    }
    return false;
}

int main (string[] args) {
    if (args.length < 3) {
        return usage ();
    }
    string command = args[1];
    string path = args[2];
    var limits = has_flag (args, "--permissive", "--permissive") ? LottieLimits.permissive () : null;

    Animation animation;
    try {
        animation = Lottie.from_file (path, limits);
    } catch (GlottieError e) {
        stderr.printf ("glottie: %s: %s\n", path, e.message);
        return 1;
    }

    double frame = 0;
    int size = 512;
    int count = 0;
    int start_frame = 0;
    double fps = 0;
    string output = "";
    string raw_output = "";
    int probe_x = -1;
    int probe_y = -1;

    for (int i = 3; i < args.length; i++) {
        string? v = arg_value (args, ref i, "-f", "--frame");
        if (v != null) {
            frame = double.parse (v);
            continue;
        }
        v = arg_value (args, ref i, "-s", "--size");
        if (v != null) {
            size = int.parse (v);
            continue;
        }
        v = arg_value (args, ref i, "-n", "--count");
        if (v != null) {
            count = int.parse (v);
            continue;
        }
        v = arg_value (args, ref i, "", "--start-frame");
        if (v != null) {
            start_frame = int.parse (v);
            continue;
        }
        v = arg_value (args, ref i, "", "--fps");
        if (v != null) {
            fps = double.parse (v);
            continue;
        }
        v = arg_value (args, ref i, "-o", "--output");
        if (v != null) {
            output = v;
            continue;
        }
        v = arg_value (args, ref i, "", "--raw");
        if (v != null) {
            raw_output = v;
            continue;
        }
        v = arg_value (args, ref i, "-x", "--x");
        if (v != null) {
            probe_x = int.parse (v);
            continue;
        }
        v = arg_value (args, ref i, "-y", "--y");
        if (v != null) {
            probe_y = int.parse (v);
            continue;
        }
        if (args[i] == "--permissive") {
            continue;
        }
        stderr.printf ("glottie: unknown argument '%s'\n", args[i]);
        return usage ();
    }

    switch (command) {
    case "info":
        stdout.printf ("name:      %s\n", animation.name);
        stdout.printf ("canvas:    %gx%g\n", animation.width, animation.height);
        stdout.printf ("fps:       %g\n", animation.framerate);
        stdout.printf ("frames:    %d (%g..%g)\n", animation.frame_count, animation.in_point, animation.out_point);
        stdout.printf ("duration:  %.3fs\n", animation.duration);
        stdout.printf ("layers:    %d\n", animation.layer_count);
        stdout.printf ("shapes:    %d\n", animation.shape_count);
        stdout.printf ("comps:     %u\n", animation.assets.length ());
        stdout.printf ("hash:      %s\n", Glottie.Checksum.hex64 (animation.content_hash));
        PackRef? pack = null;
        try {
            pack = PackRef.from_file (path);
        } catch (GlottieError e) {
            pack = null;
        }
        if (pack != null) {
            stdout.printf ("pack:      %s / %s%s\n", pack.pack, pack.part,
                pack.number != null ? " #" + pack.number : "");
            stdout.printf ("command:   %s\n", pack.command ());
            if (pack.bot != null) {
                stdout.printf ("bot:       %s\n", pack.bot);
            }
        }
        return 0;
    case "render":
    {
        if (size < 1) {
            size = 512;
        }
        var renderer = new Renderer (animation, size);
        var fb = renderer.render (frame);
        var rgba = fb.to_rgba ();
        if (raw_output != "") {
            try {
                FileUtils.set_contents (raw_output, (string) rgba, rgba.length);
            } catch (FileError e) {
                stderr.printf ("glottie: %s\n", e.message);
                return 1;
            }
        }
        if (output == "") {
            output = "frame-%d.png".printf ((int) frame);
        }
        if (output.has_suffix (".rgba") || output.has_suffix (".raw")) {
            try {
                FileUtils.set_contents (output, (string) rgba, rgba.length);
            } catch (FileError e) {
                stderr.printf ("glottie: %s\n", e.message);
                return 1;
            }
        } else {
            var png = Png.encode_rgba (rgba, fb.width, fb.height);
            try {
                FileUtils.set_contents (output, (string) png, png.length);
            } catch (FileError e) {
                stderr.printf ("glottie: %s\n", e.message);
                return 1;
            }
        }
        stdout.printf ("%s (%dx%d, frame %g)\n", output, fb.width, fb.height, frame);
        return 0;
    }
    case "frames":
    {
        string dir = output == "" ? "frames" : output;
        try {
            DirUtils.create_with_parents (dir, 493);
        } catch (FileError e) {
            stderr.printf ("glottie: %s\n", e.message);
            return 1;
        }
        double step = fps > 0 ? animation.framerate / fps : 1.0;
        int total = count > 0 ? count : (int) Math.floor ((animation.out_point - animation.in_point) / step);
        if (total < 1) {
            total = 1;
        }
        var renderer = new Renderer (animation, size);
        for (int i = 0; i < total; i++) {
            double f = animation.in_point + (start_frame + i) * step;
            var fb = renderer.render (f);
            var png = Png.encode_rgba (fb.to_rgba (), fb.width, fb.height);
            string file = Path.build_filename (dir, "frame-%04d.png".printf (i));
            try {
                FileUtils.set_contents (file, (string) png, png.length);
            } catch (FileError e) {
                stderr.printf ("glottie: %s\n", e.message);
                return 1;
            }
        }
        stdout.printf ("%d frames in %s at %dx%d\n", total, dir, size, size);
        return 0;
    }
    case "probe":
    {
        if (probe_x < 0 || probe_y < 0) {
            return usage ();
        }
        var renderer = new Renderer (animation, size);
        var fb = renderer.render (frame);
        if (probe_x >= fb.width || probe_y >= fb.height) {
            stderr.printf ("glottie: probe out of bounds\n");
            return 1;
        }
        uint32 p = fb.pixels[probe_y * fb.width + probe_x];
        stdout.printf ("%u %u %u %u\n", (p >> 16) & 0xFF, (p >> 8) & 0xFF, p & 0xFF, (p >> 24) & 0xFF);
        return 0;
    }
    default:
        return usage ();
    }
}
