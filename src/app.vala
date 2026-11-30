public class EmailApp : Gtk.Application {
    private ConfigManager cfg;
    private GLib.List<Account> accounts;
    private GlobalSettings global;
    private GLib.NetworkMonitor netmon;
    private bool offline = false;
    private GLib.HashTable<string, ImapMonitor> monitors =
        new GLib.HashTable<string, ImapMonitor> (GLib.str_hash, GLib.str_equal);
    // UIDs already seen per account (only notify on *new* ones; skip old mail on first sync)
    private GLib.HashTable<string, GLib.HashTable<string, bool>> known =
        new GLib.HashTable<string, GLib.HashTable<string, bool>> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, bool> first_sync =
        new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);

    private MainWindow win;
    private TrayManager tray;
    private Notifier notifier;
    private GLib.HashTable<string, bool> account_error =
        new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);

    public EmailApp () {
        GLib.Object (application_id: "com.example.email-notify", flags: ApplicationFlags.FLAGS_NONE);
    }

    protected override void startup () {
        base.startup ();
        // Dev runs (./build/email-notify) also find data/icons without install
        var theme = Gtk.IconTheme.get_default ();
        string cwd_icons = GLib.Path.build_filename (GLib.Environment.get_current_dir (), "data", "icons");
        theme.append_search_path (cwd_icons);
        cfg = new ConfigManager ();
        accounts = cfg.load ();
        global = cfg.load_global ();
        notifier = new Notifier ("Email Notify");

        tray = new TrayManager ();
        tray.activate.connect (() => {
            if (win == null) return;
            if (win.is_visible ()) win.hide ();
            else { win.present (); win.show_all (); }
        });
        tray.refresh_requested.connect (() => { refresh_all (); });
        tray.quit_requested.connect (() => { quit_app (); });

        // A2: offline awareness
        netmon = GLib.NetworkMonitor.get_default ();
        if (netmon != null) {
            netmon.network_changed.connect (on_network_changed);
        }

        var mi_acc = new GLib.SimpleAction ("accounts", null);
        mi_acc.activate.connect (() => { open_settings (); });
        add_action (mi_acc);
    }

    protected override void activate () {
        if (win == null) {
            win = new MainWindow (this);
            win.set_accounts (accounts);
            win.open_homepage_requested.connect (open_homepage);
            win.refresh_requested.connect (() => { refresh_all (); });
            win.manage_accounts_requested.connect (() => { open_settings (); });
            if (accounts.length () == 0) {
                // First run: pop the account manager directly
                GLib.Idle.add (() => { open_settings (); return false; });
            }
        }
        win.present_centered ();
        if (netmon != null && !netmon.get_network_available ()) {
            // Starting offline: don't connect, show offline state
            offline = true;
            if (win != null) win.set_status ("Network offline, waiting for reconnect…");
            tray.set_error (true);
            Logger.log ("app", "NET", "starting offline, waiting");
        } else {
            restart_monitors ();
        }
        update_tray ();
    }

    protected override void shutdown () {
        stop_all_monitors ();
        base.shutdown ();
    }

    private void quit_app () {
        if (win != null) {
            // Quitting from tray must really destroy the window; delete_event only hides it
            win.destroy ();
        }
        quit ();
    }

    // A2: network change callback
    private void on_network_changed (bool available) {
        if (available) {
            if (!offline) return;
            offline = false;
            Logger.log ("app", "NET", "network back, rebuilding monitors");
            restart_monitors ();
            if (win != null) win.set_status ("Network back, monitors rebuilt");
        } else {
            if (offline) return;
            offline = true;
            Logger.log ("app", "NET", "network lost, pausing monitors");
            stop_all_monitors ();
            tray.set_error (true);
            if (win != null) win.set_status ("Network offline, waiting for reconnect…");
        }
        update_tray ();
    }

    private void restart_monitors () {
        stop_all_monitors ();
        if (offline) return;
        known.remove_all ();
        first_sync.remove_all ();
        foreach (var a in accounts) {
            known.insert (a.id, new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal));
            first_sync.insert (a.id, true);
            var mon = new ImapMonitor (a);
            // Apply the global poll interval to running monitors
            mon.poll_interval_min = global.poll_interval_min;
            mon.mails_updated.connect (on_mails);
            mon.status_changed.connect (on_status);
            // A4: UIDVALIDITY change -> drop dedup state, full resync
            ImapMonitor mref = mon;
            mon.validity_changed.connect ((old_v, new_v) => {
                var seen = known.lookup (mref.account.id);
                if (seen != null) seen.remove_all ();
                first_sync.insert (mref.account.id, true);
                Logger.log (mref.account.display_name (), "UIDVALIDITY",
                    "changed %u -> %u, cleared dedup for full resync".printf (old_v, new_v));
                if (win != null) win.set_status ("UIDVALIDITY changed, full resync done");
            });
            // A4: show last-sync time after each successful fetch
            mon.sync_finished.connect ((acc) => {
                var m = monitors.lookup (acc.id);
                if (m != null && m.last_sync != null && win != null) {
                    win.set_last_sync ("Last sync " + m.last_sync.format ("%H:%M:%S"));
                }
            });
            monitors.insert (a.id, mon);
            mon.start ();
        }
        update_tray ();
    }

    private void stop_all_monitors () {
        foreach (var id in monitors.get_keys ()) {
            var m = monitors.lookup (id);
            if (m != null) m.stop ();
        }
        monitors.remove_all ();
    }

    private void refresh_all () {
        foreach (var id in monitors.get_keys ()) {
            var m = monitors.lookup (id);
            if (m != null) m.request_refresh ();
        }
        if (win != null) win.set_status ("Refreshing…");
    }

    private Account? find_account (string id) {
        foreach (var a in accounts) {
            if (a.id == id) return a;
        }
        return null;
    }

    // C2: DND check (incl. overnight). [start, end), left-closed; start==end means no DND.
    private bool is_dnd_now () {
        if (global == null || !global.dnd_enabled) return false;
        int s = global.dnd_start_hour;
        int e = global.dnd_end_hour;
        if (s == e) return false;
        var now = new GLib.DateTime.now_local ();
        int h = now.get_hour ();
        if (s < e) {
            return h >= s && h < e;
        } else {
            // Overnight: e.g. 23->7 counts 23 plus 0-6 as DND
            return h >= s || h < e;
        }
    }

    private void play_new_mail_sound () {
        try {
            GLib.Process.spawn_command_line_async ("canberra-gtk-play -i mail-message-new");
        } catch (GLib.Error e) {
            // No canberra / no sound card is normal, ignore
        }
    }

    private void on_mails (Account account, GLib.List<MailInfo> mails) {
        account_error.insert (account.id, false);
        if (win != null) win.update_mails (account, mails);
        // New-mail detection
        var seen = known.lookup (account.id);
        if (seen == null) {
            seen = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
            known.insert (account.id, seen);
        }
        bool is_first = first_sync.lookup (account.id);
        bool dnd = is_dnd_now ();
        bool notified_any = false;
        foreach (var m in mails) {
            if (!seen.contains (m.uid)) {
                seen.insert (m.uid, true);
                if (!is_first) {
                    // C2: account muted -> still update list but skip popup/sound
                    if (!account.notify_enabled) continue;
                    // C2: DND hours skip popup+sound
                    if (dnd) continue;
                    notifier.show_new_mail (account.display_name (), m.from, m.subject,
                        account.id, (aid) => { open_homepage (aid); });
                    notified_any = true;
                }
            }
        }
        // C2: sound only when something actually popped (no DND/muted/first-sync)
        if (notified_any && global != null && global.sound_enabled && !dnd) {
            play_new_mail_sound ();
        }
        // Drop read mails (no longer in UNSEEN on the server) to avoid unbounded growth
        var cur = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
        foreach (var m in mails) cur.insert (m.uid, true);
        foreach (var k in seen.get_keys ()) {
            if (!cur.contains (k)) seen.remove (k);
        }
        if (is_first) first_sync.insert (account.id, false);
        update_tray ();
    }

    private void on_status (Account account, string status) {
        if (status.contains ("auth") || status.contains ("Auth") || status.contains ("fail"))
            account_error.insert (account.id, true);
        else if (status.contains ("Connected"))
            account_error.insert (account.id, false);
        if (win != null)
            win.set_status ("%s: %s".printf (account.display_name (), ImapErrorClassify.friendly (status)));
        update_tray ();
    }

    private void update_tray () {
        int total = (win != null) ? win.total_unread () : 0;
        var per = (win != null) ? win.unread_per_account () : null;
        bool any_err = offline;
        foreach (var id in account_error.get_keys ()) {
            if (account_error.lookup (id)) { any_err = true; break; }
        }
        tray.set_error (any_err);
        string tip = "Email monitor\n";
        if (accounts.length () == 0) {
            tip += "No accounts configured; click the tray to show the main window";
        } else {
            foreach (var a in accounts) {
                int c = 0;
                if (per != null && per.contains (a.id))
                    c = per.lookup (a.id);
                tip += "%s: %d unread\n".printf (a.display_name (), c);
            }
            tip += "%d total unread".printf (total);
        }
        tray.set_unread (total, tip);
    }

    private void open_homepage (string account_id) {
        var a = find_account (account_id);
        if (a == null) return;
        string url = (a.homepage ?? "").strip ();
        if (url == "") url = "https://mail.qq.com";
        try {
            Gtk.show_uri_on_window (win, url, Gdk.CURRENT_TIME);
        } catch (GLib.Error e) {
            warning ("open %s failed: %s", url, e.message);
        }
    }

    // C3: autostart (XDG). Keep the StatusIcon approach, no ayatana dependency.
    private string autostart_dest () {
        return GLib.Path.build_filename (GLib.Environment.get_user_config_dir (),
            "autostart", "email-notify.desktop");
    }

    public bool is_autostart () {
        return GLib.FileUtils.test (autostart_dest (), GLib.FileTest.EXISTS);
    }

    public void set_autostart (bool on) {
        string dest = autostart_dest ();
        if (on) {
            string dir = GLib.Path.get_dirname (dest);
            GLib.DirUtils.create_with_parents (dir, 0755);
            // Source: dev-tree data/ first, then system install path
            string src = GLib.Path.build_filename (GLib.Environment.get_current_dir (),
                "data", "email-notify.desktop");
            if (!GLib.FileUtils.test (src, GLib.FileTest.EXISTS)) {
                src = "/usr/share/applications/email-notify.desktop";
            }
            try {
                var fsrc = GLib.File.new_for_path (src);
                var fdst = GLib.File.new_for_path (dest);
                if (fsrc.query_exists (null)) {
                    fsrc.copy (fdst, GLib.FileCopyFlags.OVERWRITE, null, null);
                }
            } catch (GLib.Error e) {
                warning ("set autostart failed: %s", e.message);
            }
        } else {
            if (GLib.FileUtils.test (dest, GLib.FileTest.EXISTS))
                GLib.FileUtils.remove (dest);
        }
    }

    private void open_settings () {
        var dlg = new SettingsDialog (win, accounts, global, is_autostart ());
        int resp = dlg.run ();
        if (resp == Gtk.ResponseType.OK) {
            accounts = dlg.get_result ();
            GlobalSettings ng = dlg.take_global ();
            bool want_auto = dlg.get_autostart ();
            cfg.save (accounts);
            cfg.save_global (ng);
            global = ng;
            set_autostart (want_auto);
            if (win != null) win.set_accounts (accounts);
            // C4: apply poll to running monitors (effective on next IDLE timeout without rebuild)
            foreach (var id in monitors.get_keys ()) {
                var m = monitors.lookup (id);
                if (m != null) m.poll_interval_min = global.poll_interval_min;
            }
            // Rebuild monitors on account add/remove (keeps first-sync-no-popup logic)
            restart_monitors ();
            update_tray ();
        }
        dlg.destroy ();
    }
}
