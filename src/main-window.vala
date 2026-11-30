public class MainWindow : Gtk.ApplicationWindow {
    public signal void open_homepage_requested (string account_id);
    public signal void refresh_requested ();
    public signal void manage_accounts_requested ();

    private Gtk.ListStore store;
    private Gtk.TreeView view;
    private Gtk.ComboBoxText filter_combo;
    private Gtk.SearchEntry search_entry;
    private Gtk.Label status_label;
    private Gtk.Label sync_label;
    private GLib.HashTable<string, Account> accounts = new GLib.HashTable<string, Account> (GLib.str_hash, GLib.str_equal);
    private string current_filter = ""; // "" = all
    private string search_text = "";

    enum Col {
        ACC_ID = 0,
        ACC_NAME,
        UID,
        AVATAR,
        FROM,
        SUBJECT,
        DATE,
        HOMEPAGE,
        ATTACH_ICON,
        FLAG_ICON,
        N_COLS
    }

    public MainWindow (Gtk.Application app) {
        GLib.Object (application: app, title: "Email Notify");
        set_default_size (820, 480);
        // On multi-monitor setups the WM may place the first window at the
        // top-left of the primary screen; force primary-screen center
        // (only on first show, then remember the user position).
        set_position (Gtk.WindowPosition.CENTER);
        // Icon: Iconify mdi:email (data/icons/.../apps/email-notify.svg)
        set_icon_name ("email-notify");

        var vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        add (vbox);

        // Toolbar
        var toolbar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        toolbar.margin = 8;
        vbox.pack_start (toolbar, false, false, 0);

        toolbar.pack_start (new Gtk.Label ("Account:"), false, false, 0);
        filter_combo = new Gtk.ComboBoxText ();
        filter_combo.append ("", "All accounts");
        filter_combo.set_active_id ("");
        filter_combo.changed.connect (() => {
            string? id = filter_combo.get_active_id ();
            current_filter = id ?? "";
            view_filter_refresh ();
        });
        toolbar.pack_start (filter_combo, false, false, 0);

        // C1: filter by subject+sender (combined with the account filter in TreeModelFilter.visible_func)
        search_entry = new Gtk.SearchEntry ();
        search_entry.set_placeholder_text ("Search subject/sender…");
        search_entry.set_hexpand (true);
        search_entry.search_changed.connect (() => {
            search_text = (search_entry.get_text () ?? "").strip ().down ();
            view_filter_refresh ();
        });
        toolbar.pack_start (search_entry, true, true, 0);

        var btn_refresh = new Gtk.Button.with_label ("Refresh");
        btn_refresh.set_image (new Gtk.Image.from_icon_name ("email-notify-refresh", Gtk.IconSize.BUTTON));
        btn_refresh.set_always_show_image (true);
        btn_refresh.clicked.connect (() => { refresh_requested (); });
        toolbar.pack_start (btn_refresh, false, false, 0);

        var btn_open = new Gtk.Button.with_label ("Open Webmail");
        btn_open.set_image (new Gtk.Image.from_icon_name ("email-notify-open", Gtk.IconSize.BUTTON));
        btn_open.set_always_show_image (true);
        btn_open.set_tooltip_text ("Open the selected account's homepage in the default browser; enter your password there.");
        btn_open.clicked.connect (open_selected_homepage);
        toolbar.pack_start (btn_open, false, false, 0);

        var btn_acc = new Gtk.Button.with_label ("Accounts");
        btn_acc.set_image (new Gtk.Image.from_icon_name ("email-notify-accounts", Gtk.IconSize.BUTTON));
        btn_acc.set_always_show_image (true);
        btn_acc.clicked.connect (() => { manage_accounts_requested (); });
        toolbar.pack_end (btn_acc, false, false, 0);

        // List
        store = new Gtk.ListStore (Col.N_COLS,
            typeof (string), typeof (string), typeof (string),
            typeof (string), typeof (string), typeof (string),
            typeof (string), typeof (string), typeof (string),
            typeof (string));

        view = new Gtk.TreeView.with_model (store);
        view.headers_visible = true;
        view.activate_on_single_click = false;
        add_column ("Account", Col.ACC_NAME, 130);
        add_avatar_column ();
        add_column ("From", Col.FROM, 170);
        add_column ("Subject", Col.SUBJECT, 300);
        add_icon_column ("Attach", Col.ATTACH_ICON, 46);
        add_icon_column ("Flag", Col.FLAG_ICON, 46);
        view.append_column (make_column ("Date", Col.DATE, 150));
        view.row_activated.connect (on_row_activated);

        var scroll = new Gtk.ScrolledWindow (null, null);
        scroll.set_policy (Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scroll.add (view);
        vbox.pack_start (scroll, true, true, 0);

        var hint = new Gtk.Label ("Read-only: the local list never marks mail as read. Click a row to open that account's homepage in the default browser.");
        hint.set_xalign (0);
        hint.margin = 6;
        hint.get_style_context ().add_class ("dim-label");
        vbox.pack_start (hint, false, false, 0);

        status_label = new Gtk.Label ("Not started");
        status_label.set_xalign (0);
        status_label.margin = 6;
        vbox.pack_start (status_label, false, false, 0);

        // A4: last-sync line (small, does not crowd the main status line)
        sync_label = new Gtk.Label ("");
        sync_label.set_xalign (0);
        sync_label.margin = 6;
        sync_label.margin_top = 0;
        var attrs = new Pango.AttrList ();
        attrs.insert (Pango.AttrSize.new_absolute (9 * Pango.SCALE));
        sync_label.set_attributes (attrs);
        vbox.pack_start (sync_label, false, false, 0);

        delete_event.connect ((e) => {
            // Clicking X only hides to tray, does not quit
            hide ();
            return true;
        });
    }

    private bool first_shown = true;

    // Force primary-screen center on first show (on multi-monitor setups the
    // WM otherwise drops the window at the primary top-left), then remember
    // the user-dragged position without forcing again.
    public void present_centered () {
        present ();
        show_all ();
        if (!first_shown) return;
        first_shown = false;
        GLib.Idle.add (() => {
            center_on_primary ();
            return false;
        });
    }

    private void center_on_primary () {
        var display = get_display ();
        if (display == null) return;
        Gdk.Monitor? mon = display.get_primary_monitor ();
        if (mon == null && display.get_n_monitors () > 0)
            mon = display.get_monitor (0);
        if (mon == null) return;
        Gdk.Rectangle geo = mon.get_geometry ();
        int w, h;
        get_size (out w, out h);
        if (w <= 1 || h <= 1) {
            w = 820; h = 480;
        }
        move (geo.x + (geo.width - w) / 2, geo.y + (geo.height - h) / 2);
    }

    private void add_column (string title, int col_id, int width) {
        var col = make_column (title, col_id, width);
        view.append_column (col);
    }

    private Gtk.TreeViewColumn make_column (string title, int col_id, int width) {
        var cell = new Gtk.CellRendererText ();
        cell.ellipsize = Pango.EllipsizeMode.END;
        var col = new Gtk.TreeViewColumn.with_attributes (title, cell, "text", col_id);
        col.set_min_width (width);
        col.set_resizable (true);
        col.set_sort_column_id (col_id);
        return col;
    }

    private void add_avatar_column () {
        // Initial-letter avatar column: no Cairo custom drawing, just show the
        // upper-cased first character of the sender via CellRendererText.
        // A hashed light background is not feasible (CellRendererText has no
        // round background), so only the "[X]" style initial is shown.
        var cell = new Gtk.CellRendererText ();
        cell.xalign = 0.5f;
        var col = new Gtk.TreeViewColumn.with_attributes ("Avatar", cell, "text", Col.AVATAR);
        col.set_min_width (46);
        col.set_resizable (false);
        col.set_sort_column_id (Col.AVATAR);
        view.append_column (col);
    }

    private void add_icon_column (string title, int col_id, int width) {
        var cell = new Gtk.CellRendererPixbuf ();
        cell.stock_size = Gtk.IconSize.MENU;
        // No icon shown when icon-name is null/""
        var col = new Gtk.TreeViewColumn.with_attributes (title, cell, "icon-name", col_id);
        col.set_min_width (width);
        col.set_resizable (false);
        col.set_sort_column_id (col_id);
        view.append_column (col);
    }

    // Heuristic icon rules (documented):
    // MailInfo only carries account_id/uid/from/subject/date with no
    // attachment/flag fields (FETCH is intentionally not extended).
    // So attach/flag are only heuristic by subject keywords, not real server flags:
    // attach: subject contains "attach"/attachment (case-insensitive);
    // flag: subject contains "important"/"urgent"/"!".
    private static string? attach_icon_for (string subject) {
        if (subject == null) return null;
        string s = subject.down ();
        if (s.contains ("attach"))
            return "email-notify-attach";
        return null;
    }

    private static string? flag_icon_for (string subject) {
        if (subject == null) return null;
        string s = subject.down ();
        if (s.contains ("important") || s.contains ("urgent") || s.contains ("!"))
            return "email-notify-flag";
        return null;
    }

    private static string avatar_for (string from) {
        if (from == null || from.strip () == "") return "?";
        string t = from.strip ();
        // First character upper-cased (ASCII safe; CJK etc. return the first char as-is)
        unichar c = t.get_char (0);
        return "%s".printf (c.to_string ().up ());
    }

    public void set_accounts (GLib.List<Account> list) {
        accounts.remove_all ();
        string keep = current_filter;
        filter_combo.remove_all ();
        filter_combo.append ("", "All accounts");
        foreach (var a in list) {
            accounts.insert (a.id, a);
            filter_combo.append (a.id, a.display_name ());
        }
        // Restore the previous filter
        bool found = false;
        if (keep != null && keep != "") {
            foreach (var a in list) {
                if (a.id == keep) { found = true; break; }
            }
        }
        current_filter = found ? keep : "";
        filter_combo.set_active_id (current_filter);
        view_filter_refresh ();
    }

    public void update_mails (Account account, GLib.List<MailInfo> mails) {
        // Drop old rows of this account first
        Gtk.TreeIter iter;
        bool valid = store.get_iter_first (out iter);
        while (valid) {
            string aid;
            store.get (iter, Col.ACC_ID, out aid);
            bool next_valid;
            if (aid == account.id) {
                next_valid = store.remove (ref iter);
            } else {
                next_valid = store.iter_next (ref iter);
            }
            valid = next_valid;
        }
        foreach (var m in mails) {
            Gtk.TreeIter it;
            store.append (out it);
            store.set (it,
                Col.ACC_ID, account.id,
                Col.ACC_NAME, account.display_name (),
                Col.UID, m.uid,
                Col.AVATAR, avatar_for (m.from),
                Col.FROM, m.from,
                Col.SUBJECT, m.subject,
                Col.DATE, m.date,
                Col.HOMEPAGE, account.homepage,
                Col.ATTACH_ICON, attach_icon_for (m.subject),
                Col.FLAG_ICON, flag_icon_for (m.subject));
        }
        view_filter_refresh ();
        update_status_default ();
    }

    public void set_status (string text) {
        status_label.set_text (text);
    }

    // A4: last-sync display (called by app after sync_finished)
    public void set_last_sync (string text) {
        sync_label.set_text (text ?? "");
    }

    private void update_status_default () {
        int n = 0;
        Gtk.TreeIter iter;
        bool valid = store.get_iter_first (out iter);
        while (valid) { n++; valid = store.iter_next (ref iter); }
        // Note: store is the full set here; the filtered view count is separate.
        status_label.set_text ("%d unread (passive sync; disappears after being read on web)".printf (n));
    }

    public int total_unread () {
        int n = 0;
        Gtk.TreeIter iter;
        bool valid = store.get_iter_first (out iter);
        while (valid) { n++; valid = store.iter_next (ref iter); }
        return n;
    }

    public GLib.HashTable<string, int> unread_per_account () {
        var ht = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
        Gtk.TreeIter iter;
        bool valid = store.get_iter_first (out iter);
        while (valid) {
            string aid;
            store.get (iter, Col.ACC_ID, out aid);
            int? cur = ht.lookup (aid);
            ht.insert (aid, (cur ?? 0) + 1);
            valid = store.iter_next (ref iter);
        }
        return ht;
    }

    private void view_filter_refresh () {
        // Combined filter: account filter (current_filter) + search filter
        // (search_text matched against subject/from, case-insensitive)
        var filter = new Gtk.TreeModelFilter (store, null);
        string f = current_filter;
        string q = search_text ?? "";
        filter.set_visible_func ((model, iter) => {
            if (f != null && f != "") {
                string aid;
                model.get (iter, Col.ACC_ID, out aid);
                if (aid != f) return false;
            }
            if (q != null && q != "") {
                string subj, from;
                model.get (iter, Col.SUBJECT, out subj, Col.FROM, out from);
                string hay = "%s %s".printf (from ?? "", subj ?? "").down ();
                if (!hay.contains (q)) return false;
            }
            return true;
        });
        view.set_model (filter);
    }

    private void on_row_activated (Gtk.TreePath path, Gtk.TreeViewColumn col) {
        open_selected_homepage ();
    }

    private void open_selected_homepage () {
        Gtk.TreeSelection sel = view.get_selection ();
        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        string aid = "";
        string homepage = "";
        if (sel.get_selected (out model, out iter)) {
            model.get (iter, Col.ACC_ID, out aid, Col.HOMEPAGE, out homepage);
        } else {
            // No selection: decide by the current filter
            if (current_filter != null && current_filter != "") {
                aid = current_filter;
            } else {
                // All accounts and nothing selected: take the first row
                Gtk.TreeIter it;
                if (store.get_iter_first (out it)) {
                    store.get (it, Col.ACC_ID, out aid, Col.HOMEPAGE, out homepage);
                }
            }
        }
        if (aid != null && aid != "")
            open_homepage_requested (aid);
    }
}
