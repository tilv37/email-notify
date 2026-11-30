// Header decoding helper: handles RFC2047 encoded-words (B/Q) without gmime.
// Only serves the "subject list" display.

public class MailUtils : GLib.Object {

    public static string decode_header_value (string raw) {
        if (raw == null) return "";
        string s = raw.strip ();
        // Unfold continuations
        s = s.replace ("\r\n ", " ").replace ("\r\n\t", " ").replace ("\n ", " ");
        try {
            var re = new GLib.Regex ("=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?=", GLib.RegexCompileFlags.CASELESS);
            GLib.MatchInfo mi;
            string out = "";
            int last = 0;
            if (re.match (s, 0, out mi)) {
                do {
                    int m_start, m_end;
                    mi.fetch_pos (0, out m_start, out m_end);
                    out += s.substring (last, m_start - last);
                    string charset = mi.fetch (1);
                    string enc = mi.fetch (2).up ();
                    string text = mi.fetch (3);
                    string decoded = "";
                    if (enc == "B") {
                        // Whitespace may be folded; pad before decoding
                        string b = text.strip ().replace (" ", "").replace ("\t", "");
                        while (b.length % 4 != 0) b += "=";
                        uint8[] bytes = GLib.Base64.decode (b);
                        // NUL-terminate for convenient string handling
                        bytes += (uint8) 0;
                        decoded = convert_bytes ((string) bytes, charset);
                    } else {
                        decoded = decode_q (text, charset);
                    }
                    out += decoded;
                    last = m_end;
                } while (mi.next ());
                out += s.substring (last);
                return out.strip ();
            }
        } catch (GLib.Error e) {
            warning ("decode header failed: %s", e.message);
        }
        return s;
    }

    private static string convert_bytes (string raw_bytes, string charset) {
        if (charset == null || charset == "") return raw_bytes;
        string cs = charset.up ().replace ("-", "").replace ("_", "");
        // Normalize common CJK encodings
        string to_try = charset;
        if (cs == "GB2312" || cs == "GBK" || cs == "GB18030")
            to_try = "GB18030";
        try {
            // raw_bytes is really a byte string; take the bytes back out and convert to UTF-8
            uint8[] data = raw_bytes.data[0:raw_bytes.length];
            // GLib.convert needs NUL-terminated handling; use string+len here
            string res = GLib.convert ((string) data, (long) data.length, "UTF-8", to_try);
            return res;
        } catch (GLib.Error e) {
            // Unsupported charset: return as-is instead of crashing
            return raw_bytes;
        }
    }

    private static string decode_q (string text, string charset) {
        // Q encoding: _ => space, =XX => byte
        var buf = new GLib.ByteArray ();
        int i = 0;
        while (i < text.length) {
            char c = text[i];
            if (c == '_') {
                buf.append ({ (uint8) ' ' });
                i++;
            } else if (c == '=' && i + 2 < text.length) {
                string hex = text.substring (i + 1, 2);
                uint v = 0;
                bool ok = true;
                for (int k = 0; k < 2; k++) {
                    char h = hex[k];
                    v <<= 4;
                    if (h >= '0' && h <= '9') v += (uint) (h - '0');
                    else if (h >= 'A' && h <= 'F') v += (uint) (h - 'A' + 10);
                    else if (h >= 'a' && h <= 'f') v += (uint) (h - 'a' + 10);
                    else { ok = false; break; }
                }
                if (ok) {
                    buf.append ({ (uint8) v });
                    i += 3;
                } else {
                    buf.append ({ (uint8) c });
                    i++;
                }
            } else {
                buf.append ({ (uint8) c });
                i++;
            }
        }
        buf.append ({ (uint8) 0 });
        return convert_bytes ((string) buf.data, charset);
    }

    public static string cleanup_address (string raw) {
        // "Name <a@qq.com>" is too long verbatim; extract a display name or the bare address
        if (raw == null) return "";
        string d = decode_header_value (raw);
        // Prefer the display name outside <...>
        int l = d.last_index_of ("<");
        int r = d.last_index_of (">");
        if (l >= 0 && r > l) {
            string name_part = d.substring (0, l).strip ().replace ("\"", "");
            string addr = d.substring (l + 1, r - l - 1).strip ();
            if (name_part != "") return name_part;
            return addr;
        }
        return d;
    }
}
