// Account config: non-sensitive fields live in a KeyFile (0600); passwords live in the libsecret keyring.
// Migration: a password left in the ini counts as legacy data; load() moves it into the keyring when
// possible and save() cleans it up.

public class Account : GLib.Object {
    public string id { get; set; default = ""; }
    public string name { get; set; default = ""; }
    public string imap_host { get; set; default = ""; }
    public int imap_port { get; set; default = 993; }
    public bool use_tls { get; set; default = true; }
    public string username { get; set; default = ""; }
    public string password { get; set; default = ""; }
    // Page opened on click/notification, e.g. https://mail.qq.com; configured by the user
    public string homepage { get; set; default = "https://mail.qq.com"; }
    public bool notify_enabled { get; set; default = true; }

    public Account (string id = "") {
        this.id = id;
    }

    public string display_name () {
        if (name != null && name != "")
            return name;
        if (username != null && username != "")
            return username;
        return id;
    }
}

public class GlobalSettings : GLib.Object {
    public int poll_interval_min { get; set; default = 5; }
    public int fetch_limit { get; set; default = 50; }
    public bool dnd_enabled { get; set; default = false; }
    public int dnd_start_hour { get; set; default = 23; }
    public int dnd_end_hour { get; set; default = 7; }
    public bool sound_enabled { get; set; default = false; }
}

// libsecret keyring wrapper: one entry per account, keyed by account-id + username.
public class SecretStore : GLib.Object {
    private static Secret.Schema? _schema = null;

    public static unowned Secret.Schema get_schema () {
        if (_schema == null) {
            _schema = new Secret.Schema ("com.example.email-notify.Account",
                Secret.SchemaFlags.DONT_MATCH_NAME,
                "account-id", Secret.SchemaAttributeType.STRING,
                "username", Secret.SchemaAttributeType.STRING,
                null);
        }
        return _schema;
    }

    public static string? lookup_password (Account a) {
        try {
            string? pw = Secret.password_lookup_sync (get_schema (), null,
                "account-id", a.id ?? "",
                "username", a.username ?? "",
                null);
            return pw;
        } catch (GLib.Error e) {
            // Missing/unavailable keyring (no daemon, headless) is normal; stay silent and
            // let the caller fall back to the ini value so monitoring keeps working.
            return null;
        }
    }

    public static bool store_password (Account a) {
        string pw = a.password ?? "";
        if (pw == "")
            return true; // nothing to store; treat as success to avoid false alarms without a keyring
        try {
            string label = "email-notify " + a.display_name ();
            return Secret.password_store_sync (get_schema (),
                Secret.COLLECTION_DEFAULT, label, pw, null,
                "account-id", a.id ?? "",
                "username", a.username ?? "",
                null);
        } catch (GLib.Error e) {
            warning ("secret store failed for '%s': %s", a.display_name (), e.message);
            return false;
        }
    }
}

// IMAP error classifier feeding friendly strings to the app layer (TLS / auth / connection).
public class ImapErrorClassify : GLib.Object {
    public static bool is_tls (string msg) {
        if (msg == null)
            return false;
        string m = msg.up ();
        return m.contains ("CERT") || m.contains ("TLS")
            || m.contains ("SSL") || m.contains ("HANDSHAKE");
    }

    public static bool is_auth (string msg) {
        if (msg == null)
            return false;
        string m = msg.up ();
        return m.contains ("AUTH") || m.contains ("LOGIN")
            || m.contains ("INVALID") || m.contains ("AUTHENTICATIONFAILED");
    }

    public static string friendly (string msg) {
        if (msg == null || msg == "")
            return "Connection failed; check the network and account settings";
        if (is_tls (msg))
            return "Untrusted certificate or TLS failure; check host/port";
        if (is_auth (msg))
            return "Wrong username or password (authentication failed); check account settings";
        return "Connection failed; check network and host/port: " + msg;
    }
}

public class ConfigManager : GLib.Object {
    public string config_path { get; private set; }

    public ConfigManager () {
        string dir = GLib.Path.build_filename (GLib.Environment.get_user_config_dir (), "email-notify");
        GLib.DirUtils.create_with_parents (dir, 0700);
        config_path = GLib.Path.build_filename (dir, "accounts.ini");
    }

    public GLib.List<Account> load () {
        var list = new GLib.List<Account> ();
        var kf = new GLib.KeyFile ();
        try {
            if (!GLib.FileUtils.test (config_path, GLib.FileTest.EXISTS))
                return list;
            kf.load_from_file (config_path, GLib.KeyFileFlags.NONE);
        } catch (GLib.Error e) {
            warning ("load config failed: %s", e.message);
            return list;
        }
        foreach (string group in kf.get_groups ()) {
            if (group == "global")
                continue;
            var a = new Account (group);
            try { a.name = kf.get_string (group, "name"); } catch { }
            try { a.imap_host = kf.get_string (group, "imap_host"); } catch { }
            try { a.imap_port = (int) kf.get_integer (group, "imap_port"); } catch { a.imap_port = 993; }
            try { a.use_tls = kf.get_boolean (group, "use_tls"); } catch { a.use_tls = true; }
            try { a.username = kf.get_string (group, "username"); } catch { }
            try { a.homepage = kf.get_string (group, "homepage"); } catch { a.homepage = "https://mail.qq.com"; }
            try { a.notify_enabled = kf.get_boolean (group, "notify_enabled"); } catch { a.notify_enabled = true; }
            string? ini_pw = null;
            try { ini_pw = kf.get_string (group, "password"); } catch { }
            a.password = ini_pw ?? "";
            if (ini_pw != null && ini_pw != "") {
                // Legacy data: move into the keyring on a best-effort basis. Keep the in-memory
                // value on failure so monitoring continues; the stale ini entry is cleaned by save().
                SecretStore.store_password (a);
            }
            // Keyring wins: override the in-memory password on hit, keep the ini value otherwise.
            string? kp = SecretStore.lookup_password (a);
            if (kp != null)
                a.password = kp;
            if (a.imap_host == null) a.imap_host = "";
            if (a.username == null) a.username = "";
            if (a.password == null) a.password = "";
            if (a.homepage == null || a.homepage == "") a.homepage = "https://mail.qq.com";
            if (a.imap_port <= 0) a.imap_port = 993;
            list.append (a);
        }
        return list;
    }

    public void save (GLib.List<Account> accounts) {
        // Read global settings first so rewriting does not drop the [global] section.
        GlobalSettings gs = load_global ();
        var kf = new GLib.KeyFile ();
        foreach (var a in accounts) {
            kf.set_string (a.id, "name", a.name ?? "");
            kf.set_string (a.id, "imap_host", a.imap_host ?? "");
            kf.set_integer (a.id, "imap_port", a.imap_port);
            kf.set_boolean (a.id, "use_tls", a.use_tls);
            kf.set_string (a.id, "username", a.username ?? "");
            kf.set_string (a.id, "homepage", a.homepage ?? "https://mail.qq.com");
            kf.set_boolean (a.id, "notify_enabled", a.notify_enabled);
            // No passwords in the ini anymore: defensively remove stale keys
            // (a fresh KeyFile has no old values; ignore missing-key errors).
            try { kf.remove_key (a.id, "password"); } catch (GLib.Error e) { }
            if (!SecretStore.store_password (a)) {
                // Keyring unavailable: fall back to the ini so monitoring keeps working.
                kf.set_string (a.id, "password", a.password ?? "");
                warning ("keyring unavailable, kept ini password for '%s'", a.display_name ());
            }
        }
        kf.set_integer ("global", "poll_interval_min", gs.poll_interval_min);
        kf.set_integer ("global", "fetch_limit", gs.fetch_limit);
        kf.set_boolean ("global", "dnd_enabled", gs.dnd_enabled);
        kf.set_integer ("global", "dnd_start_hour", gs.dnd_start_hour);
        kf.set_integer ("global", "dnd_end_hour", gs.dnd_end_hour);
        kf.set_boolean ("global", "sound_enabled", gs.sound_enabled);
        try {
            kf.save_to_file (config_path);
            // 0600 is the floor when a fallback password is written to the ini
            GLib.FileUtils.chmod (config_path, 0600);
        } catch (GLib.Error e) {
            warning ("save config failed: %s", e.message);
        }
    }

    public GlobalSettings load_global () {
        var gs = new GlobalSettings ();
        var kf = new GLib.KeyFile ();
        try {
            if (!GLib.FileUtils.test (config_path, GLib.FileTest.EXISTS))
                return gs;
            kf.load_from_file (config_path, GLib.KeyFileFlags.NONE);
        } catch (GLib.Error e) {
            warning ("load global failed: %s", e.message);
            return gs;
        }
        try { gs.poll_interval_min = (int) kf.get_integer ("global", "poll_interval_min"); } catch { }
        try { gs.fetch_limit = (int) kf.get_integer ("global", "fetch_limit"); } catch { }
        try { gs.dnd_enabled = kf.get_boolean ("global", "dnd_enabled"); } catch { }
        try { gs.dnd_start_hour = (int) kf.get_integer ("global", "dnd_start_hour"); } catch { }
        try { gs.dnd_end_hour = (int) kf.get_integer ("global", "dnd_end_hour"); } catch { }
        try { gs.sound_enabled = kf.get_boolean ("global", "sound_enabled"); } catch { }
        if (gs.poll_interval_min <= 0) gs.poll_interval_min = 5;
        if (gs.fetch_limit <= 0) gs.fetch_limit = 50;
        if (gs.dnd_start_hour < 0 || gs.dnd_start_hour > 23) gs.dnd_start_hour = 23;
        if (gs.dnd_end_hour < 0 || gs.dnd_end_hour > 23) gs.dnd_end_hour = 7;
        return gs;
    }

    public void save_global (GlobalSettings gs) {
        var kf = new GLib.KeyFile ();
        try {
            if (GLib.FileUtils.test (config_path, GLib.FileTest.EXISTS))
                kf.load_from_file (config_path, GLib.KeyFileFlags.NONE);
        } catch (GLib.Error e) {
            warning ("load config for save_global failed: %s", e.message);
        }
        kf.set_integer ("global", "poll_interval_min", gs.poll_interval_min);
        kf.set_integer ("global", "fetch_limit", gs.fetch_limit);
        kf.set_boolean ("global", "dnd_enabled", gs.dnd_enabled);
        kf.set_integer ("global", "dnd_start_hour", gs.dnd_start_hour);
        kf.set_integer ("global", "dnd_end_hour", gs.dnd_end_hour);
        kf.set_boolean ("global", "sound_enabled", gs.sound_enabled);
        try {
            kf.save_to_file (config_path);
            GLib.FileUtils.chmod (config_path, 0600);
        } catch (GLib.Error e) {
            warning ("save global failed: %s", e.message);
        }
    }

    public string new_id (GLib.List<Account> existing) {
        int n = 1;
        bool ok = false;
        string cand = "";
        while (!ok) {
            cand = "acc%d".printf (n);
            ok = true;
            foreach (var a in existing) {
                if (a.id == cand) { ok = false; break; }
            }
            if (!ok) n++;
        }
        return cand;
    }
}
