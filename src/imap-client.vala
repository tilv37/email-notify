// Read-only IMAP monitor: one TLS connection per account, SEARCH + FETCH + IDLE.
// Never sends STORE/EXPUNGE, never alters \Seen.

public class MailInfo : GLib.Object {
    public string account_id { get; set; default = ""; }
    public string uid { get; set; default = ""; }
    public string from { get; set; default = ""; }
    public string subject { get; set; default = ""; }
    public string date { get; set; default = ""; }
}

public class ImapMonitor : GLib.Object {
    public Account account { get; construct; }

    public signal void mails_updated (Account account, GLib.List<MailInfo> mails);
    public signal void status_changed (Account account, string status);
    // A3: mailbox rebuild (UIDVALIDITY change) notification; per-fetch completion notification
    public signal void validity_changed (uint32 old_v, uint32 new_v);
    public signal void sync_finished (Account account);

    // A1: fallback poll interval (minutes), 0 = IDLE only
    public int poll_interval_min { get; set; default = 5; }
    // A3: UIDVALIDITY parsed from SELECT responses; last_uid/last_sync for UI/diagnostics
    public uint32 uid_validity { get; set; default = 0; }
    public string last_uid { get; private set; default = ""; }
    public GLib.DateTime? last_sync { get; private set; default = null; }
    private uint32 last_uid_validity = 0;

    private bool running = false;
    private Thread<void>? worker = null;
    private GLib.Mutex write_mutex = GLib.Mutex ();
    private GLib.SocketConnection? conn = null;
    private GLib.TlsConnection? tls_conn = null;
    private GLib.DataInputStream? din = null;
    private GLib.DataOutputStream? dout = null;
    private int tag_seq = 0;
    private string idle_tag = "";
    private bool in_idle = false;

    public ImapMonitor (Account account) {
        GLib.Object (account: account);
    }

    public void start () {
        if (running) return;
        running = true;
        worker = new Thread<void> ("imap-%s".printf (account.id), worker_func);
        if (worker == null) {
            warning ("thread create failed");
            Logger.log (account.display_name (), "THREAD", "thread create failed");
            running = false;
        }
    }

    public void stop () {
        running = false;
        // Close the connection from another thread to unblock a hanging read_line
        try {
            if (conn != null) conn.close ();
        } catch { }
        if (worker != null) {
            worker.join ();
            worker = null;
        }
        conn = null; tls_conn = null; din = null; dout = null;
    }

    public void request_refresh () {
        // Send DONE while in IDLE so the worker resyncs immediately; ignored otherwise
        write_mutex.lock ();
        bool do_done = in_idle;
        write_mutex.unlock ();
        if (do_done) {
            try { raw_write ("DONE\r\n"); } catch { }
        }
    }

    private string next_tag () {
        tag_seq++;
        return "A%04d".printf (tag_seq);
    }

    private void emit_status (string s) {
        string msg = s;
        GLib.Idle.add (() => {
            if (running) status_changed (account, msg);
            return false;
        });
    }

    private void emit_mails (GLib.List<MailInfo> mails) {
        // Deep-copy the pointer list to the main thread (MailInfo is a GObject, refcounted)
        var copy = new GLib.List<MailInfo> ();
        foreach (var m in mails) copy.append (m);
        GLib.Idle.add (() => {
            mails_updated (account, copy);
            return false;
        });
    }

    private void worker_func () {
        int fail_count = 0;
        while (running) {
            try {
                emit_status ("Connecting…");
                connect_and_login ();
                fail_count = 0;
                emit_status ("Connected");
                // Main loop: fetch once -> wait in IDLE for pushes
                while (running) {
                    var mails = fetch_unseen ();
                    emit_mails (mails);
                    // Enter IDLE until new mail / timeout / external DONE
                    bool changed = idle_wait ();
                    if (!running) break;
                    if (changed) {
                        // Changed: resync immediately (top of loop)
                        continue;
                    } else {
                        // Timeout: NOOP keepalive, then loop (fetch_unseen at loop top = fallback poll)
                        try { do_noop (); } catch (GLib.Error e) {
                            warning ("noop failed, reconnect: %s", e.message);
                            Logger.log (account.display_name (), "NOOP", "noop failed, reconnect: %s".printf (e.message));
                            break; // break inner loop, reconnect
                        }
                    }
                }
            } catch (GLib.Error e) {
                if (!running) break;
                fail_count++;
                string msg = e.message;
                warning ("[%s] %s", account.display_name (), msg);
                Logger.log (account.display_name (), "ERROR", msg);
                // Don't hammer on auth failures: wait 5 minutes
                bool auth_fail = msg.contains ("AUTH") || msg.contains ("LOGIN") || msg.contains ("Invalid") || msg.contains ("AUTHENTICATIONFAILED");
                emit_status (auth_fail ? "Authentication failed, check the auth code" : "Connection failed, retrying…");
                close_conn ();
                int wait_s = auth_fail ? 300 : int.min (30 * fail_count, 300);
                for (int i = 0; i < wait_s && running; i++)
                    Thread.usleep (1000000);
            }
        }
        close_conn ();
        emit_status ("Stopped");
    }

    private void close_conn () {
        try { if (conn != null) conn.close (); } catch { }
        conn = null; tls_conn = null; din = null; dout = null;
        write_mutex.lock ();
        in_idle = false;
        write_mutex.unlock ();
    }

    private void connect_and_login () throws GLib.Error {
        close_conn ();
        var client = new GLib.SocketClient ();
        // 30s is enough for connect/handshake; IDLE uses the timeout mapping below, no reconnect
        client.set_timeout (30);
        bool implicit_tls = account.use_tls && account.imap_port == 993;
        client.set_tls (implicit_tls);
        var addr = new GLib.InetSocketAddress.from_string (account.imap_host, (uint16) account.imap_port);
        GLib.SocketAddress addr2 = (GLib.SocketAddress) addr;
        if (addr == null) {
            // Hostname: let SocketClient resolve it
            conn = client.connect_to_host (account.imap_host, (uint16) account.imap_port, null);
        } else {
            conn = client.connect (addr2, null);
        }
        // 993 implicit TLS is handshaked directly by SocketClient; 143 + use_tls goes plaintext + STARTTLS upgrade
        din = new GLib.DataInputStream (conn.get_input_stream ());
        dout = new GLib.DataOutputStream (conn.get_output_stream ());

        string? greet = raw_read_line ();
        if (greet == null) throw new GLib.IOError.FAILED ("No IMAP greeting");
        // A5 STARTTLS: upgrade after the plaintext greeting (993 implicit TLS already handshaked, skipped here)
        if (account.use_tls && !implicit_tls) {
            string tls_tag = next_tag ();
            raw_write ("%s STARTTLS\r\n".printf (tls_tag));
            expect_ok (tls_tag);
            try {
                GLib.SocketConnectable? identity = new GLib.NetworkAddress (account.imap_host, (uint16) account.imap_port);
                var tls = GLib.TlsClientConnection.new ((GLib.IOStream) conn, identity);
                // Blocking handshake on the worker thread is acceptable
                tls.handshake (null);
                tls_conn = tls;
                din = new GLib.DataInputStream (tls.get_input_stream ());
                dout = new GLib.DataOutputStream (tls.get_output_stream ());
                Logger.log (account.display_name (), "STARTTLS", "upgrade ok");
            } catch (GLib.Error e) {
                Logger.log (account.display_name (), "STARTTLS", "failed: %s".printf (e.message));
                throw new GLib.IOError.FAILED ("STARTTLS failed: %s".printf (e.message));
            }
        }
        // LOGIN (quote-escape passwords with special chars)
        string tag = next_tag ();
        raw_write ("%s LOGIN %s %s\r\n".printf (tag, quote_string (account.username), quote_string (account.password)));
        expect_ok (tag);
        // SELECT INBOX (plain SELECT is fine for read-only; we never write flags.
        // EXAMINE would be safer but some servers don't support it, SELECT is universal)
        // A3: also parse UIDVALIDITY from the response (* OK [UIDVALIDITY 12345]) to detect rebuilds
        tag = next_tag ();
        raw_write ("%s SELECT INBOX\r\n".printf (tag));
        uint32 parsed_validity = 0;
        while (true) {
            string? line = raw_read_line ();
            if (line == null) throw new GLib.IOError.FAILED ("SELECT connection lost");
            if (line.contains ("UIDVALIDITY")) {
                uint32 v = parse_uidvalidity (line);
                if (v != 0) parsed_validity = v;
            }
            if (line.has_prefix (tag + " ")) {
                if (!line.contains ("OK")) throw new GLib.IOError.FAILED ("SELECT failed: " + line);
                break;
            }
            // Ignore other untagged lines
        }
        if (parsed_validity != 0) {
            uint32 old_v = last_uid_validity;
            uid_validity = parsed_validity;
            if (old_v != 0 && old_v != parsed_validity) {
                // UIDVALIDITY change = mailbox rebuilt, old UIDs all invalid: signal upper layer to drop dedup state
                uint32 o = old_v, n = parsed_validity;
                GLib.Idle.add (() => {
                    validity_changed (o, n);
                    return false;
                });
                Logger.log (account.display_name (), "UIDVALIDITY", "changed %u -> %u".printf (o, n));
            }
            last_uid_validity = parsed_validity;
        }
    }

    private static uint32 parse_uidvalidity (string line) {
        int i = line.index_of ("UIDVALIDITY");
        if (i < 0) return 0;
        string rest = line.substring (i + "UIDVALIDITY".length).strip ();
        string num = "";
        for (int k = 0; k < rest.length; k++) {
            char c = rest[k];
            if (c >= '0' && c <= '9')
                num += "%c".printf (c);
            else if (num != "")
                break;
        }
        if (num == "") return 0;
        int v = 0;
        if (int.try_parse (num, out v) && v > 0)
            return (uint32) v;
        return 0;
    }

    private static string quote_string (string s) {
        return "\"%s\"".printf (s.replace ("\\", "\\\\").replace ("\"", "\\\""));
    }

    private void do_noop () throws GLib.Error {
        string tag = next_tag ();
        raw_write ("%s NOOP\r\n".printf (tag));
        expect_ok (tag);
    }

    private GLib.List<MailInfo> fetch_unseen () throws GLib.Error {
        var result = new GLib.List<MailInfo> ();
        string tag = next_tag ();
        raw_write ("%s UID SEARCH UNSEEN\r\n".printf (tag));
        var uids = new GLib.List<string> ();
        while (true) {
            string? line = raw_read_line ();
            if (line == null) throw new GLib.IOError.FAILED ("SEARCH connection lost");
            if (line.has_prefix ("* SEARCH")) {
                string rest = line.substring ("* SEARCH".length).strip ();
                if (rest != "") {
                    foreach (string p in rest.split (" ")) {
                        string t = p.strip ();
                        if (t != "") uids.append (t);
                    }
                }
            } else if (line.has_prefix (tag + " ")) {
                if (!line.contains ("OK")) throw new GLib.IOError.FAILED ("SEARCH failed: " + line);
                break;
            }
        }
        // Only take the newest 50 to avoid stalling on huge unread counts (e.g. QQ)
        int total = (int) uids.length ();
        int start = int.max (0, total - 50);
        int idx = 0;
        foreach (string uid in uids) {
            if (idx < start) { idx++; continue; }
            if (!running) break;
            try {
                var mi = fetch_one (uid);
                if (mi != null) result.append (mi);
            } catch (GLib.Error e) {
                warning ("fetch %s failed: %s", uid, e.message);
                Logger.log (account.display_name (), "FETCH", "fetch %s failed: %s".printf (uid, e.message));
            }
            idx++;
        }
        // Newest first: UIDs increase monotonically, sort descending
        result.sort ((a, b) => {
            int ai = 0, bi = 0;
            int.try_parse (((MailInfo) a).uid, out ai);
            int.try_parse (((MailInfo) b).uid, out bi);
            if (ai < bi) return 1;
            if (ai > bi) return -1;
            return 0;
        });
        // A3: record max UID + sync time, notify the upper layer that this sync finished
        int max_n = 0;
        string max_uid = "";
        foreach (string u in uids) {
            int n = 0;
            if (int.try_parse (u, out n) && n > max_n) {
                max_n = n;
                max_uid = u;
            }
        }
        if (max_uid != "") last_uid = max_uid;
        last_sync = new GLib.DateTime.now_local ();
        GLib.Idle.add (() => {
            sync_finished (account);
            return false;
        });
        return result;
    }

    private MailInfo? fetch_one (string uid) throws GLib.Error {
        string tag = next_tag ();
        raw_write ("%s UID FETCH %s BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)]\r\n".printf (tag, uid));
        uint8[]? literal = null;
        // Read until the literal block
        while (true) {
            string? line = raw_read_line ();
            if (line == null) throw new GLib.IOError.FAILED ("FETCH connection lost");
            if (line.has_prefix (tag + " ")) break; // single-fetch: literal follows the untagged line; find literal first, then consume OK
            int lb = line.last_index_of ("{");
            int rb = line.last_index_of ("}");
            if (lb >= 0 && rb > lb) {
                string num = line.substring (lb + 1, rb - lb - 1);
                int n = int.parse (num);
                literal = raw_read_bytes (n);
                // Consume the trailing ")"/OK lines
                break;
            }
        }
        // Consume until tagged OK
        while (true) {
            string? line = raw_read_line ();
            if (line == null) break;
            if (line.has_prefix (tag + " ")) break;
            // Ignore extra FETCH trailers
            if (line.strip () == ")") continue;
        }
        if (literal == null) return null;
        literal += (uint8) 0;
        string headers = (string) literal;
        string from = "", subject = "", date = "";
        string cur_key = "";
        string cur_val = "";
        foreach (string rawline in headers.split ("\r\n")) {
            string line = rawline;
            if (line == "") continue;
            if (line[0] == ' ' || line[0] == '\t') {
                cur_val += " " + line.strip ();
            } else {
                if (cur_key != "") store_header (cur_key, cur_val, ref from, ref subject, ref date);
                int ci = line.index_of (":");
                if (ci > 0) {
                    cur_key = line.substring (0, ci).strip ().up ();
                    cur_val = line.substring (ci + 1).strip ();
                } else {
                    cur_key = ""; cur_val = "";
                }
            }
        }
        if (cur_key != "") store_header (cur_key, cur_val, ref from, ref subject, ref date);
        var mi = new MailInfo ();
        mi.account_id = account.id;
        mi.uid = uid;
        mi.from = MailUtils.cleanup_address (from);
        mi.subject = MailUtils.decode_header_value (subject);
        if (mi.subject == "") mi.subject = "(No subject)";
        mi.date = date.strip ();
        return mi;
    }

    private static void store_header (string key, string val, ref string from, ref string subject, ref string date) {
        if (key == "FROM") from = val;
        else if (key == "SUBJECT") subject = val;
        else if (key == "DATE") date = val;
    }

    // IDLE: returns true = possible new mail, resync; false = timeout, NOOP keepalive needed
    private bool idle_wait () throws GLib.Error {
        string tag = next_tag ();
        write_mutex.lock ();
        idle_tag = tag;
        in_idle = true;
        write_mutex.unlock ();
        raw_write ("%s IDLE\r\n".printf (tag));
        string? cont = raw_read_line ();
        if (cont == null || !cont.has_prefix ("+")) {
            write_mutex.lock (); in_idle = false; write_mutex.unlock ();
            throw new GLib.IOError.FAILED ("Server does not support IDLE");
        }
        // Blocking read for pushes; A1 fallback poll: poll_interval_min<=0 means IDLE only (cap 25 min per RFC),
        // otherwise cap = min(poll, 25min); timing out back to the loop top (fetch_unseen) equals polling
        int cap = poll_interval_min <= 0 ? 25 * 60 : int.min (poll_interval_min * 60, 25 * 60);
        int waited = 0;
        while (running && waited < cap) {
            string? line = raw_read_line_timeout (60);
            if (line == null) {
                waited += 60; // 60s without push, keep waiting (don't disconnect)
                continue;
            }
            string up = line.up ();
            if (up.contains ("EXISTS") || up.contains ("RECENT") || up.contains ("EXPUNGE") || up.contains ("FETCH")) {
                raw_write ("DONE\r\n");
                // Consume until tagged OK
                while (true) {
                    string? l2 = raw_read_line ();
                    if (l2 == null) break;
                    if (l2.has_prefix (tag + " ")) break;
                }
                write_mutex.lock (); in_idle = false; write_mutex.unlock ();
                return true;
            }
            if (line.has_prefix (tag + " ")) {
                write_mutex.lock (); in_idle = false; write_mutex.unlock ();
                return false;
            }
        }
        // Timeout: proactive DONE
        try { raw_write ("DONE\r\n"); } catch { }
        while (true) {
            string? l2 = raw_read_line_timeout (10);
            if (l2 == null) break;
            if (l2.has_prefix (tag + " ")) break;
        }
        write_mutex.lock (); in_idle = false; write_mutex.unlock ();
        return false;
    }

    // ---- low-level I/O ----
    private void raw_write (string s) throws GLib.Error {
        write_mutex.lock ();
        try {
            if (dout == null) throw new GLib.IOError.FAILED ("Not connected");
            dout.put_string (s);
            dout.flush ();
        } finally {
            write_mutex.unlock ();
        }
    }

    private string? raw_read_line () throws GLib.Error {
        if (din == null) throw new GLib.IOError.FAILED ("Not connected");
        try {
            return din.read_line (null);
        } catch (GLib.Error e) {
            // Preserve the timeout type so IDLE can treat timeout as "no push" instead of fatal
            if (e is GLib.IOError.TIMED_OUT || e.message.down ().contains ("timed out"))
                throw new GLib.IOError.TIMED_OUT ("Socket I/O timed out");
            throw new GLib.IOError.FAILED ("Read failed: %s".printf (e.message));
        }
    }

    private string? raw_read_line_timeout (int seconds) throws GLib.Error {
        // Poll-based timeout: wait until readable, return null on timeout (keep IDLE open)
        if (conn == null || din == null) throw new GLib.IOError.FAILED ("Not connected");
        var sock = conn.get_socket ();
        // Must be called on the worker thread
        bool readable = false;
        try {
            readable = sock.condition_timed_wait (GLib.IOCondition.IN, (int64) seconds * 1000000, null);
        } catch (GLib.Error e) {
            // GIO surfaces timeout as an exception rather than false; treat uniformly as no push
            if (e is GLib.IOError.TIMED_OUT || e.message.down ().contains ("timed out"))
                return null;
            throw e;
        }
        if (!readable)
            return null;
        try {
            return raw_read_line ();
        } catch (GLib.Error e) {
            if (e is GLib.IOError.TIMED_OUT || e.message.down ().contains ("timed out"))
                return null;
            throw e;
        }
    }

    private uint8[] raw_read_bytes (int n) throws GLib.Error {
        if (din == null) throw new GLib.IOError.FAILED ("Not connected");
        uint8[] buf = new uint8[n];
        size_t got = 0;
        while (got < n) {
            ssize_t r = din.read (buf[got:n], null);
            if (r <= 0) throw new GLib.IOError.FAILED ("literal read interrupted");
            got += (size_t) r;
        }
        return buf;
    }

    private void expect_ok (string tag) throws GLib.Error {
        while (true) {
            string? line = raw_read_line ();
            if (line == null) throw new GLib.IOError.FAILED ("AUTH connection lost");
            if (line.has_prefix (tag + " ")) {
                if (line.contains ("OK")) return;
                throw new GLib.IOError.FAILED ("AUTH/command failed: " + line);
            }
            // Ignore untagged / capability lines
        }
    }
}
