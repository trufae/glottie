/* Minimal JSON reader. Objects keep their members in a list (Lottie objects are
 * small, so a linear scan beats a hash table and keeps insertion order stable),
 * strings are decoded to UTF-8, numbers to double. No external dependency. */

namespace Glottie {

public errordomain JsonError {
    SYNTAX,
    TOO_DEEP,
    TOO_LARGE
}

public class Json {
    public enum Kind {
        NUL,
        BOOL,
        NUMBER,
        STRING,
        ARRAY,
        OBJECT
    }

    public class Member {
        public string key;
        public Json value;

        public Member (string key, Json value) {
            this.key = key;
            this.value = value;
        }
    }

    public Kind kind = Kind.NUL;
    public bool boolean = false;
    public double number = 0.0;
    public string text = "";
    /** Array elements, owned by the list; empty for non-arrays. */
    public GLib.List<Json> items = new GLib.List<Json> ();
    /** Object members, owned by the list; empty for non-objects. */
    public GLib.List<Member> members = new GLib.List<Member> ();

    public static Json parse (string source) throws JsonError {
        var parser = new JsonParser (source);
        var root = parser.parse_document ();
        return root;
    }

    public bool is_object () {
        return kind == Kind.OBJECT;
    }

    public bool is_array () {
        return kind == Kind.ARRAY;
    }

    public bool is_number () {
        return kind == Kind.NUMBER;
    }

    public bool is_string () {
        return kind == Kind.STRING;
    }

    public bool has (string key) {
        return get (key) != null;
    }

    /** Last value stored under `key`, mirroring JSON.parse on duplicate keys. */
    public unowned Json? get (string key) {
        unowned Json? found = null;
        foreach (unowned Member m in members) {
            if (m.key == key) {
                found = m.value;
            }
        }
        return found;
    }

    public unowned Json? get_path (string a, string b) {
        unowned Json? first = get (a);
        if (first == null) {
            return null;
        }
        return first.get (b);
    }

    public unowned Json? at (int index) {
        int i = 0;
        foreach (unowned Json item in items) {
            if (i == index) {
                return item;
            }
            i++;
        }
        return null;
    }

    public int count () {
        if (kind == Kind.ARRAY) {
            return (int) items.length ();
        }
        if (kind == Kind.OBJECT) {
            return (int) members.length ();
        }
        return 0;
    }

    public double num (string key, double fallback = 0.0) {
        unowned Json? v = get (key);
        if (v == null) {
            return fallback;
        }
        return v.scalar (fallback);
    }

    /** Accepts booleans and Lottie's 0/1 numbers alike. */
    public bool flag (string key, bool fallback = false) {
        unowned Json? v = get (key);
        if (v == null) {
            return fallback;
        }
        if (v.kind == Kind.BOOL) {
            return v.boolean;
        }
        if (v.kind == Kind.NUMBER) {
            return v.number != 0.0;
        }
        return fallback;
    }

    public string str (string key, string fallback = "") {
        unowned Json? v = get (key);
        if (v == null || v.kind != Kind.STRING) {
            return fallback;
        }
        return v.text;
    }

    /** A number, a one-element array, or the first element of an array of numbers. */
    public double scalar (double fallback = 0.0) {
        switch (kind) {
        case Kind.NUMBER:
            return number;
        case Kind.BOOL:
            return boolean ? 1.0 : 0.0;
        case Kind.ARRAY:
            unowned Json? first = at (0);
            return first != null ? first.scalar (fallback) : fallback;
        default:
            return fallback;
        }
    }

    /** All numbers of an array, or the single number as a one-element array. */
    public double[] numbers () {
        if (kind == Kind.NUMBER) {
            var one = new double[1];
            one[0] = number;
            return one;
        }
        if (kind != Kind.ARRAY) {
            return new double[0];
        }
        var out = new double[items.length ()];
        int i = 0;
        foreach (unowned Json item in items) {
            out[i++] = item.scalar (0.0);
        }
        return out;
    }

    /** Names of the object members, for diagnostics. */
    public string[] keys () {
        var out = new string[members.length ()];
        int i = 0;
        foreach (unowned Member m in members) {
            out[i++] = m.key;
        }
        return out;
    }
}

internal class JsonParser {
    private const int max_depth = 200;

    private string src;
    private int pos = 0;
    private int size;

    public JsonParser (string source) {
        src = source;
        size = source.length;
    }

    public Json parse_document () throws JsonError {
        skip_space ();
        var value = parse_value (0);
        skip_space ();
        return value;
    }

    private void skip_space () {
        while (pos < size) {
            char c = src[pos];
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
                pos++;
            } else {
                return;
            }
        }
    }

    private Json parse_value (int depth) throws JsonError {
        if (depth > max_depth) {
            throw new JsonError.TOO_DEEP ("JSON nested deeper than %d", max_depth);
        }
        if (pos >= size) {
            throw new JsonError.SYNTAX ("unexpected end of JSON");
        }
        char c = src[pos];
        switch (c) {
        case '{':
            return parse_object (depth);
        case '[':
            return parse_array (depth);
        case '"':
            var s = new Json ();
            s.kind = Json.Kind.STRING;
            s.text = parse_string ();
            return s;
        case 't':
            expect_literal ("true");
            var t = new Json ();
            t.kind = Json.Kind.BOOL;
            t.boolean = true;
            return t;
        case 'f':
            expect_literal ("false");
            var f = new Json ();
            f.kind = Json.Kind.BOOL;
            return f;
        case 'n':
            expect_literal ("null");
            return new Json ();
        default:
            return parse_number ();
        }
    }

    private void expect_literal (string literal) throws JsonError {
        if (pos + literal.length > size || src[pos:pos + literal.length] != literal) {
            throw new JsonError.SYNTAX ("expected '%s' at byte %d", literal, pos);
        }
        pos += literal.length;
    }

    private Json parse_object (int depth) throws JsonError {
        var obj = new Json ();
        obj.kind = Json.Kind.OBJECT;
        pos++;  // '{'
        skip_space ();
        if (pos < size && src[pos] == '}') {
            pos++;
            return obj;
        }
        while (true) {
            skip_space ();
            if (pos >= size || src[pos] != '"') {
                throw new JsonError.SYNTAX ("expected object key at byte %d", pos);
            }
            string key = parse_string ();
            skip_space ();
            if (pos >= size || src[pos] != ':') {
                throw new JsonError.SYNTAX ("expected ':' at byte %d", pos);
            }
            pos++;
            skip_space ();
            var value = parse_value (depth + 1);
            obj.members.append (new Json.Member (key, value));
            skip_space ();
            if (pos >= size) {
                throw new JsonError.SYNTAX ("unterminated object");
            }
            char c = src[pos];
            pos++;
            if (c == ',') {
                continue;
            }
            if (c == '}') {
                return obj;
            }
            throw new JsonError.SYNTAX ("expected ',' or '}' at byte %d", pos - 1);
        }
    }

    private Json parse_array (int depth) throws JsonError {
        var arr = new Json ();
        arr.kind = Json.Kind.ARRAY;
        pos++;  // '['
        skip_space ();
        if (pos < size && src[pos] == ']') {
            pos++;
            return arr;
        }
        while (true) {
            skip_space ();
            var value = parse_value (depth + 1);
            arr.items.append (value);
            skip_space ();
            if (pos >= size) {
                throw new JsonError.SYNTAX ("unterminated array");
            }
            char c = src[pos];
            pos++;
            if (c == ',') {
                continue;
            }
            if (c == ']') {
                return arr;
            }
            throw new JsonError.SYNTAX ("expected ',' or ']' at byte %d", pos - 1);
        }
    }

    private string parse_string () throws JsonError {
        pos++;  // opening quote
        var sb = new GLib.StringBuilder ();
        while (true) {
            if (pos >= size) {
                throw new JsonError.SYNTAX ("unterminated string");
            }
            char c = src[pos++];
            if (c == '"') {
                return sb.str;
            }
            if (c != '\\') {
                sb.append_c (c);
                continue;
            }
            if (pos >= size) {
                throw new JsonError.SYNTAX ("unterminated escape");
            }
            char esc = src[pos++];
            switch (esc) {
            case '"':
                sb.append_c ('"');
                break;
            case '\\':
                sb.append_c ('\\');
                break;
            case '/':
                sb.append_c ('/');
                break;
            case 'b':
                sb.append_c ('\b');
                break;
            case 'f':
                sb.append_c ('\f');
                break;
            case 'n':
                sb.append_c ('\n');
                break;
            case 'r':
                sb.append_c ('\r');
                break;
            case 't':
                sb.append_c ('\t');
                break;
            case 'u':
                uint32 cp = parse_hex4 ();
                if (cp >= 0xD800 && cp <= 0xDBFF && pos + 5 < size && src[pos] == '\\' && src[pos + 1] == 'u') {
                    int save = pos;
                    pos += 2;
                    uint32 low = parse_hex4 ();
                    if (low >= 0xDC00 && low <= 0xDFFF) {
                        cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
                    } else {
                        pos = save;
                    }
                }
                append_utf8 (sb, cp);
                break;
            default:
                throw new JsonError.SYNTAX ("bad escape '\\%c'", esc);
            }
        }
    }

    private uint32 parse_hex4 () throws JsonError {
        if (pos + 4 > size) {
            throw new JsonError.SYNTAX ("short \\u escape");
        }
        uint32 value = 0;
        for (int i = 0; i < 4; i++) {
            char c = src[pos++];
            uint32 digit;
            if (c >= '0' && c <= '9') {
                digit = c - '0';
            } else if (c >= 'a' && c <= 'f') {
                digit = 10 + (c - 'a');
            } else if (c >= 'A' && c <= 'F') {
                digit = 10 + (c - 'A');
            } else {
                throw new JsonError.SYNTAX ("bad hex digit '%c'", c);
            }
            value = (value << 4) | digit;
        }
        return value;
    }

    private static void append_utf8 (GLib.StringBuilder sb, uint32 cp) {
        if (cp < 0x80) {
            sb.append_c ((char) cp);
        } else if (cp < 0x800) {
            sb.append_c ((char) (0xC0 | (cp >> 6)));
            sb.append_c ((char) (0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            sb.append_c ((char) (0xE0 | (cp >> 12)));
            sb.append_c ((char) (0x80 | ((cp >> 6) & 0x3F)));
            sb.append_c ((char) (0x80 | (cp & 0x3F)));
        } else {
            sb.append_c ((char) (0xF0 | (cp >> 18)));
            sb.append_c ((char) (0x80 | ((cp >> 12) & 0x3F)));
            sb.append_c ((char) (0x80 | ((cp >> 6) & 0x3F)));
            sb.append_c ((char) (0x80 | (cp & 0x3F)));
        }
    }

    private Json parse_number () throws JsonError {
        int start = pos;
        if (pos < size && (src[pos] == '-' || src[pos] == '+')) {
            pos++;
        }
        while (pos < size) {
            char c = src[pos];
            if ((c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E' || c == '-' || c == '+') {
                pos++;
            } else {
                break;
            }
        }
        if (pos == start) {
            throw new JsonError.SYNTAX ("unexpected character at byte %d", pos);
        }
        var out = new Json ();
        out.kind = Json.Kind.NUMBER;
        out.number = double.parse (src[start:pos]);
        return out;
    }
}

}
