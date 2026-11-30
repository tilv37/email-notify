public class SettingsDialog : Gtk.Dialog {
    private Gtk.ListStore acc_store;
    private Gtk.TreeView acc_view;
    private Gtk.Entry e_name;
    private Gtk.Entry e_host;
    private Gtk.SpinButton s_port;
    private Gtk.CheckButton c_tls;
    private Gtk.Entry e_user;
    private Gtk.Entry e_pass;
    private Gtk.Entry e_home;
    private Gtk.CheckButton c_notify;
    private Gtk.Button b_home_test;

    // C4: global-section widgets
    private Gtk.SpinButton s_poll;
    private Gtk.SpinButton s_fetch;
    private Gtk.CheckButton c_dnd;
    private Gtk.SpinButton s_dnd_start;
    private Gtk.SpinButton s_dnd_end;
    private Gtk.CheckButton c_sound;
    private Gtk.CheckButton c_autostart;

    private GLib.List<Account> working;
    private string selected_id = "";

    enum ACol { ID = 0, NAME, N_COLS }

    public SettingsDialog (Gtk.Window parent, GLib.List<Account> current,
                           GlobalSettings? gs = null, bool autostart = false) {
        GLib.Object (transient_for: parent, modal: true, title: "Accounts");
        set_default_size (680, 560);
        // Follow the main window (avoid drifting to a corner on multi-monitor)
        set_position (Gtk.WindowPosition.CENTER_ON_PARENT);
        add_button ("Cancel", Gtk.ResponseType.CANCEL);
        add_button ("Save", Gtk.ResponseType.OK);

        working = new GLib.List<Account> ();
        foreach (var a in current) {
            var c = new Account (a.id);
            c.name = a.name; c.imap_host = a.imap_host; c.imap_port = a.imap_port;
            c.use_tls = a.use_tls; c.username = a.username; c.password = a.password;
            c.homepage = a.homepage;
            c.notify_enabled = a.notify_enabled;
            working.append (c);
        }

        var box = get_content_area () as Gtk.Box;
        box.spacing = 8;
        box.margin = 10;

        var paned = new Gtk.Paned (Gtk.Orientation.HORIZONTAL);
        box.pack_start (paned, true, true, 0);

        // Left: list + add/remove
        var left = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        acc_store = new Gtk.ListStore (ACol.N_COLS, typeof (string), typeof (string));
        acc_view = new Gtk.TreeView.with_model (acc_store);
        var cell = new Gtk.CellRendererText ();
        var col = new Gtk.TreeViewColumn.with_attributes ("Account", cell, "text", ACol.NAME);
        acc_view.append_column (col);
        acc_view.get_selection ().changed.connect (on_sel_changed);
        var scr = new Gtk.ScrolledWindow (null, null);
        scr.set_min_content_width (180);
        scr.add (acc_view);
        left.pack_start (scr, true, true, 0);
        var hbtn = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        var b_add = new Gtk.Button.with_label ("Add");
        b_add.clicked.connect (on_add);
        var b_del = new Gtk.Button.with_label ("Remove");
        b_del.clicked.connect (on_del);
        hbtn.pack_start (b_add, true, true, 0);
        hbtn.pack_start (b_del, true, true, 0);
        left.pack_start (hbtn, false, false, 0);
        paned.pack1 (left, false, false);

        // Right: form
        var form = new Gtk.Grid ();
        form.set_column_spacing (8);
        form.set_row_spacing (6);
        form.margin = 6;
        paned.pack2 (form, true, false);

        e_name = add_row (form, 0, "Alias:", "e.g. QQ Mail");
        e_host = add_row (form, 1, "IMAP host:", "imap.qq.com");
        s_port = new Gtk.SpinButton.with_range (1, 65535, 1);
        s_port.set_value (993);
        attach_row (form, 2, "Port:", s_port);
        c_tls = new Gtk.CheckButton.with_label ("Implicit TLS (check for 993)");
        c_tls.set_active (true);
        attach_row (form, 3, "", c_tls);
        e_user = add_row (form, 4, "Username:", "xxx@qq.com");
        e_pass = add_row (form, 5, "Auth code:", "QQ/163: app code, not login password");
        e_pass.set_visibility (false);
        e_home = add_row (form, 6, "Homepage:", "https://mail.qq.com");

        // C4: per-account notify switch + homepage test
        c_notify = new Gtk.CheckButton.with_label ("Pop up notifications for new mail (this account)");
        c_notify.set_active (true);
        form.attach (c_notify, 0, 7, 2, 1);

        b_home_test = new Gtk.Button.with_label ("Test-open homepage");
        b_home_test.set_tooltip_text ("Open the homepage address above in the default browser");
        b_home_test.clicked.connect (on_test_homepage);
        form.attach (b_home_test, 0, 8, 2, 1);

        var tip = new Gtk.Label ("Note: QQ/163 require enabling IMAP on the web side and using an app-specific auth code. Clicking a row only opens the homepage; enter your password in the browser.");
        tip.set_line_wrap (true);
        tip.set_xalign (0);
        form.attach (tip, 0, 9, 2, 1);

        // C4: global section
        var gframe = new Gtk.Frame ("Global settings");
        var ggrid = new Gtk.Grid ();
        ggrid.set_column_spacing (8);
        ggrid.set_row_spacing (6);
        ggrid.margin = 8;
        gframe.add (ggrid);
        box.pack_start (gframe, false, false, 0);

        // poll_interval: 0-60, 0=IDLE only; fetch_limit: 10-200
        s_poll = new Gtk.SpinButton.with_range (0, 60, 1);
        s_poll.set_tooltip_text ("Fallback poll interval (minutes); 0 = IDLE push only");
        var lpoll = new Gtk.Label ("Poll interval (min, 0=IDLE only):");
        lpoll.set_xalign (1);
        ggrid.attach (lpoll, 0, 0, 1, 1);
        ggrid.attach (s_poll, 1, 0, 1, 1);
        s_fetch = new Gtk.SpinButton.with_range (10, 200, 1);
        var lfetch = new Gtk.Label ("Fetch limit:");
        lfetch.set_xalign (1);
        ggrid.attach (lfetch, 2, 0, 1, 1);
        ggrid.attach (s_fetch, 3, 0, 1, 1);

        c_dnd = new Gtk.CheckButton.with_label ("Do not disturb (DND)");
        ggrid.attach (c_dnd, 0, 1, 1, 1);
        s_dnd_start = new Gtk.SpinButton.with_range (0, 23, 1);
        s_dnd_end = new Gtk.SpinButton.with_range (0, 23, 1);
        var dnd_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
        dnd_box.pack_start (s_dnd_start, false, false, 0);
        dnd_box.pack_start (new Gtk.Label ("h to"), false, false, 0);
        dnd_box.pack_start (s_dnd_end, false, false, 0);
        dnd_box.pack_start (new Gtk.Label ("h"), false, false, 0);
        ggrid.attach (dnd_box, 1, 1, 3, 1);

        c_sound = new Gtk.CheckButton.with_label ("New-mail sound");
        ggrid.attach (c_sound, 0, 2, 2, 1);
        // C3: autostart
        c_autostart = new Gtk.CheckButton.with_label ("Start at login");
        c_autostart.set_tooltip_text ("Create email-notify.desktop in ~/.config/autostart");
        ggrid.attach (c_autostart, 2, 2, 2, 1);

        // Load global initial values
        var g0 = gs ?? new GlobalSettings ();
        s_poll.set_value (g0.poll_interval_min);
        s_fetch.set_value (g0.fetch_limit);
        c_dnd.set_active (g0.dnd_enabled);
        s_dnd_start.set_value (g0.dnd_start_hour);
        s_dnd_end.set_value (g0.dnd_end_hour);
        c_sound.set_active (g0.sound_enabled);
        c_autostart.set_active (autostart);

        refresh_list ();
        show_all ();
    }

    private Gtk.Entry add_row (Gtk.Grid g, int row, string label, string ph) {
        var e = new Gtk.Entry ();
        e.set_placeholder_text (ph);
        e.set_hexpand (true);
        attach_row (g, row, label, e);
        return e;
    }

    private void attach_row (Gtk.Grid g, int row, string label, Gtk.Widget w) {
        g.attach (new Gtk.Label (label), 0, row, 1, 1);
        g.attach (w, 1, row, 1, 1);
    }

    private void on_test_homepage () {
        string h = e_home.get_text ().strip ();
        if (h != "" && !h.has_prefix ("http")) h = "https://" + h;
        if (h == "") h = "https://mail.qq.com";
        try {
            Gtk.show_uri_on_window (this, h, Gdk.CURRENT_TIME);
        } catch (GLib.Error e) {
            warning ("open homepage failed: %s", e.message);
        }
    }

    // C4: collect global settings (saved by app.save_global + applied to running monitors)
    public GlobalSettings take_global () {
        var g = new GlobalSettings ();
        g.poll_interval_min = (int) s_poll.get_value ();
        g.fetch_limit = (int) s_fetch.get_value ();
        g.dnd_enabled = c_dnd.get_active ();
        g.dnd_start_hour = (int) s_dnd_start.get_value ();
        g.dnd_end_hour = (int) s_dnd_end.get_value ();
        g.sound_enabled = c_sound.get_active ();
        // Clamp (consistent with ConfigManager.load_global)
        if (g.poll_interval_min < 0) g.poll_interval_min = 0;
        if (g.poll_interval_min > 60) g.poll_interval_min = 60;
        if (g.fetch_limit < 10) g.fetch_limit = 10;
        if (g.fetch_limit > 200) g.fetch_limit = 200;
        if (g.dnd_start_hour < 0 || g.dnd_start_hour > 23) g.dnd_start_hour = 23;
        if (g.dnd_end_hour < 0 || g.dnd_end_hour > 23) g.dnd_end_hour = 7;
        return g;
    }

    public bool get_autostart () {
        return c_autostart.get_active ();
    }

    private void refresh_list () {
        acc_store.clear ();
        foreach (var a in working) {
            Gtk.TreeIter it;
            acc_store.append (out it);
            acc_store.set (it, ACol.ID, a.id, ACol.NAME, a.display_name ());
        }
        if (selected_id == "" && working.length () > 0)
            selected_id = working.nth_data (0).id;
        load_to_form ();
    }

    private Account? find_selected () {
        foreach (var a in working) {
            if (a.id == selected_id) return a;
        }
        return null;
    }

    private void on_sel_changed () {
        save_form_to_account ();
        Gtk.TreeModel m; Gtk.TreeIter it;
        if (acc_view.get_selection ().get_selected (out m, out it)) {
            string id;
            m.get (it, ACol.ID, out id);
            selected_id = id;
            load_to_form ();
        }
    }

    private void load_to_form () {
        var a = find_selected ();
        if (a == null) {
            e_name.set_text (""); e_host.set_text (""); e_user.set_text ("");
            e_pass.set_text (""); e_home.set_text ("https://mail.qq.com");
            s_port.set_value (993); c_tls.set_active (true);
            c_notify.set_active (true);
            return;
        }
        e_name.set_text (a.name ?? "");
        e_host.set_text (a.imap_host ?? "");
        s_port.set_value (a.imap_port > 0 ? a.imap_port : 993);
        c_tls.set_active (a.use_tls);
        e_user.set_text (a.username ?? "");
        e_pass.set_text (a.password ?? "");
        e_home.set_text (a.homepage ?? "https://mail.qq.com");
        c_notify.set_active (a.notify_enabled);
    }

    private void save_form_to_account () {
        var a = find_selected ();
        if (a == null) return;
        a.name = e_name.get_text ().strip ();
        a.imap_host = e_host.get_text ().strip ();
        a.imap_port = (int) s_port.get_value ();
        a.use_tls = c_tls.get_active ();
        a.username = e_user.get_text ().strip ();
        a.password = e_pass.get_text (); // keep spaces in passwords
        string h = e_home.get_text ().strip ();
        if (h != "" && !h.has_prefix ("http")) h = "https://" + h;
        a.homepage = h != "" ? h : "https://mail.qq.com";
        a.notify_enabled = c_notify.get_active ();
        refresh_names_only ();
    }

    private void refresh_names_only () {
        // Refresh display names only, keep selection
        Gtk.TreeIter it;
        bool v = acc_store.get_iter_first (out it);
        while (v) {
            string id;
            acc_store.get (it, ACol.ID, out id);
            foreach (var a in working) {
                if (a.id == id) {
                    acc_store.set (it, ACol.NAME, a.display_name ());
                    break;
                }
            }
            v = acc_store.iter_next (ref it);
        }
    }

    private void on_add () {
        save_form_to_account ();
        int n = 1;
        string cand = "";
        while (true) {
            cand = "acc%d".printf (n);
            bool exists = false;
            foreach (var a in working) {
                if (a.id == cand) { exists = true; break; }
            }
            if (!exists) break;
            n++;
        }
        var a = new Account (cand);
        a.name = "New account";
        a.imap_host = "imap.qq.com";
        a.imap_port = 993;
        a.use_tls = true;
        a.homepage = "https://mail.qq.com";
        a.notify_enabled = true;
        working.append (a);
        selected_id = cand;
        refresh_list ();
    }

    private void on_del () {
        GLib.List<Account> next = new GLib.List<Account> ();
        foreach (var a in working) {
            if (a.id != selected_id) next.append (a);
        }
        // Rebuild the list (owning transfer is safest with GLib.List)
        working = (owned) next;
        selected_id = working.length () > 0 ? working.nth_data (0).id : "";
        refresh_list ();
    }

    public GLib.List<Account> get_result () {
        save_form_to_account ();
        var @out = new GLib.List<Account> ();
        foreach (var a in working) {
            // Skip rows with empty host/username to avoid useless reconnect storms
            if ((a.imap_host ?? "").strip () == "" || (a.username ?? "").strip () == "")
                continue;
            var c = new Account (a.id);
            c.name = a.name; c.imap_host = a.imap_host.strip (); c.imap_port = a.imap_port;
            c.use_tls = a.use_tls; c.username = a.username.strip (); c.password = a.password;
            c.homepage = a.homepage;
            c.notify_enabled = a.notify_enabled;
            @out.append (c);
        }
        return @out;
    }
}
