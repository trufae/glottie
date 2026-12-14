using Glottie;

int failures = 0;

void check (bool condition, string what) {
    if (!condition) {
        stderr.printf ("FAIL %s\n", what);
        failures++;
    }
}

void check_near (double actual, double expected, double tolerance, string what) {
    if (Math.fabs (actual - expected) > tolerance) {
        stderr.printf ("FAIL %s: got %g want %g\n", what, actual, expected);
        failures++;
    }
}

int main () {
    var root = Json.parse ("""{"a":1,"b":[1,2,3],"c":{"d":"x"},"e":true,"f":null,"g":"\u00e9\u4e16"}""");
    check_near (root.num ("a"), 1, 1e-9, "object number");
    check (root.get ("b") != null && root.get ("b").count () == 3, "array length");
    check_near (root.get ("b").at (2).scalar (), 3, 1e-9, "array element");
    check (root.get ("c").str ("d") == "x", "nested string");
    check (root.flag ("e"), "true");
    check (root.get ("f").kind == Json.Kind.NUL, "null");
    check (root.str ("g") == "é世", "unicode escapes");

    var numbers = Json.parse ("[1.5, -2e3, 0.25]");
    var values = numbers.numbers ();
    check (values.length == 3, "number array length");
    check_near (values[0], 1.5, 1e-9, "float");
    check_near (values[1], -2000, 1e-6, "exponent");

    var prop = Json.parse ("""{"a":1,"k":[{"t":0,"s":[0],"e":[100]},{"t":10,"s":[100]}]}""");
    check (prop.flag ("a"), "animated flag");
    check (prop.get ("k").count () == 2, "keyframe count");

    // invalid input throws instead of crashing
    bool threw = false;
    try {
        Json.parse ("{\"a\": }");
    } catch (JsonError e) {
        threw = true;
    }
    check (threw, "syntax error reported");

    threw = false;
    try {
        Json.parse ("[1,2");
    } catch (JsonError e) {
        threw = true;
    }
    check (threw, "unterminated array reported");

    if (failures == 0) {
        stdout.printf ("test_json: ok\n");
        return 0;
    }
    return 1;
}
