public class Notifier : GLib.Object {
    // Callback for the "Open homepage" action, fed with the account id by the upper layer (app).
    public delegate void OpenCallback (string account_id);

    private bool inited = false;

    public Notifier (string app_name) {
        inited = Notify.init (app_name);
    }

    public void show_new_mail (string account_name, string from, string subject,
                               string account_id, OpenCallback? open_cb) {
        if (!inited) return;
        try {
            string summary = "New mail · %s".printf (account_name);
            string body = "%s\n%s".printf (from, subject);
            var n = new Notify.Notification (summary, body, "email-notify-unread");
            n.set_timeout (8000);
            if (open_cb != null && account_id != null) {
                string aid = account_id;
                n.add_action ("open", "Open homepage", (notif, action) => {
                    open_cb (aid);
                });
            }
            n.show ();
        } catch (GLib.Error e) {
            warning ("notify failed: %s", e.message);
        }
    }

    // Back-compat call without an action callback: plain display only.
    public void show_new_mail_simple (string account_name, string from, string subject) {
        show_new_mail (account_name, from, subject, "", null);
    }

    public void show_status (string summary, string body) {
        if (!inited) return;
        try {
            var n = new Notify.Notification (summary, body, "dialog-information");
            n.set_timeout (5000);
            n.show ();
        } catch { }
    }

    public void uninit () {
        if (inited) Notify.uninit ();
    }
}
