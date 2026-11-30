project('email-notify', 'vala', 'c',
  version : '0.1.0',
  meson_version : '>= 0.56.0',
)

gtk_dep = dependency('gtk+-3.0')
gio_dep = dependency('gio-2.0')
notify_dep = dependency('libnotify')
secret_dep = dependency('libsecret-1')

executable('email-notify',
  'src/main.vala',
  'src/config.vala',
  'src/imap-client.vala',
  'src/mail-utils.vala',
  'src/main-window.vala',
  'src/settings-dialog.vala',
  'src/tray.vala',
  'src/notifier.vala',
  'src/app.vala',
  'src/logger.vala',
  dependencies : [gtk_dep, gio_dep, notify_dep, secret_dep],
  install : true,
  install_dir : get_option('bindir'),
)

install_data('data/email-notify.desktop',
  install_dir : get_option('datadir') / 'applications',
)

install_data('data/icons/hicolor/scalable/apps/email-notify.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps',
)
install_data('data/icons/hicolor/scalable/status/email-notify-idle.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'status',
)
install_data('data/icons/hicolor/scalable/status/email-notify-unread.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'status',
)
install_data('data/icons/hicolor/scalable/status/email-notify-error.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'status',
)
install_data('data/icons/hicolor/scalable/actions/email-notify-refresh.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'actions',
)
install_data('data/icons/hicolor/scalable/actions/email-notify-open.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'actions',
)
install_data('data/icons/hicolor/scalable/actions/email-notify-accounts.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'actions',
)
install_data('data/icons/hicolor/scalable/actions/email-notify-attach.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'actions',
)
install_data('data/icons/hicolor/scalable/actions/email-notify-flag.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'actions',
)
install_data('data/icons/hicolor/scalable/status/email-notify-mute.svg',
  install_dir : get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'status',
)
