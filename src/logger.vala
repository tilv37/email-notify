// A4 backend log: IMAP stage diagnostics go to ~/.cache/email-notify/email-notify.log.
// Thread-safe (concurrent multi-account workers); failures are silent (never break the main flow).

public class Logger : GLib.Object {
    private static GLib.Mutex mutex = GLib.Mutex ();

    public static void log (string account_name, string phase, string msg) {
        mutex.lock ();
        try {
            string dir = GLib.Path.build_filename (GLib.Environment.get_user_cache_dir (), "email-notify");
            GLib.DirUtils.create_with_parents (dir, 0755);
            string path = GLib.Path.build_filename (dir, "email-notify.log");
            var f = GLib.File.new_for_path (path);
            GLib.OutputStream? os = null;
            try {
                os = f.append_to (GLib.FileCreateFlags.NONE, null);
            } catch (GLib.Error e) {
                // append_to may fail when the file does not exist; try creating it
                try {
                    os = f.create (GLib.FileCreateFlags.NONE, null);
                } catch (GLib.Error e2) {
                    return;
                }
            }
            if (os == null) return;
            try {
                var now = new GLib.DateTime.now_local ();
                string ts = now.format ("%Y-%m-%d %H:%M:%S");
                string line = "%s [%s][%s] %s\n".printf (ts, account_name, phase, msg);
                os.write_all (line.data, null);
                os.close (null);
            } catch (GLib.Error e) {
                try { os.close (null); } catch { }
            }
        } finally {
            mutex.unlock ();
        }
    }
}
