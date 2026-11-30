// Tray icons come from Iconify MDI (Apache-2.0), bundled as a hicolor theme:
// idle=email-notify-idle (mdi:email-outline, gray)
// unread=email-notify-unread (mdi:email-alert, red)
// error=email-notify-error (mdi:email-off-outline, gray)
// Note: Gtk.StatusIcon is kept intentionally instead of ayatana-appindicator3.
// Reason: the target env lacks libayatana-appindicator3-dev and forcing it breaks the build.
// StatusIcon still works in MATE/Xfce/LXDE trays with zero extra dependencies.

public class TrayManager : GLib.Object {
    public signal void activate ();
    public signal void refresh_requested ();
    public signal void quit_requested ();

    private Gtk.StatusIcon icon;
    private Gtk.Menu menu;
    private int unread = 0;
    private bool has_error = false;

    public TrayManager () {
        icon = new Gtk.StatusIcon.from_icon_name ("email-notify-idle");
        icon.set_visible (true);
        icon.set_tooltip_text ("Email monitor: not started");
        icon.activate.connect (() => { activate (); });
        icon.popup_menu.connect (on_popup);

        menu = new Gtk.Menu ();
        var mi_show = new Gtk.MenuItem.with_label ("Show main window");
        mi_show.activate.connect (() => { activate (); });
        var mi_refresh = new Gtk.MenuItem.with_label ("Refresh now");
        mi_refresh.activate.connect (() => { refresh_requested (); });
        var mi_quit = new Gtk.MenuItem.with_label ("Quit");
        mi_quit.activate.connect (() => { quit_requested (); });
        menu.append (mi_show);
        menu.append (mi_refresh);
        menu.append (new Gtk.SeparatorMenuItem ());
        menu.append (mi_quit);
        menu.show_all ();
    }

    private void on_popup (uint button, uint time) {
        menu.popup (null, null, null, button, time);
    }

    public void set_unread (int n, string tooltip) {
        unread = n;
        update_icon ();
        icon.set_tooltip_text (tooltip);
    }

    public void set_error (bool err) {
        if (has_error == err) return;
        has_error = err;
        update_icon ();
    }

    private void update_icon () {
        // Priority: error > unread > idle
        if (has_error)
            icon.set_from_icon_name ("email-notify-error");
        else if (unread > 0)
            icon.set_from_icon_name ("email-notify-unread");
        else
            icon.set_from_icon_name ("email-notify-idle");
    }
}
