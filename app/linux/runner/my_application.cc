#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#include <stdio.h>
#include <unistd.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  gint saved_width;
  gint saved_height;
  gboolean mini;
  // Trayicon für Leisten ohne StatusNotifierItem (z. B. i3bar, XEmbed);
  // das Trayicon über D-Bus macht die Dart-Seite (lib/ui/tray.dart)
  GtkStatusIcon* status_icon;
  GtkWidget* tray_menu;
  GtkWidget* tray_play_item;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Fenster zeigen (auch nach dem Verstecken in den Tray) und nach vorn holen.
static void show_window(MyApplication* self) {
  if (self->window == nullptr) return;
  gtk_widget_show(GTK_WIDGET(self->window));
  gtk_window_deiconify(self->window);
  gtk_window_present(self->window);
}

static void hide_window(MyApplication* self) {
  if (self->window != nullptr) gtk_widget_hide(GTK_WIDGET(self->window));
}

static void toggle_window(MyApplication* self) {
  if (self->window == nullptr) return;
  if (gtk_widget_get_visible(GTK_WIDGET(self->window)) &&
      gtk_window_is_active(self->window)) {
    hide_window(self);
  } else {
    show_window(self);
  }
}

// „mync“, wenn das Icon-Thema das Symbol hat und laden kann (Paket,
// AppImage; SVG braucht librsvg), sonst nullptr – dann das PNG im Bundle.
static const gchar* tray_icon_name() {
  GtkIconTheme* theme = gtk_icon_theme_get_default();
  if (theme == nullptr) return nullptr;
  g_autoptr(GdkPixbuf) icon = gtk_icon_theme_load_icon(theme, "mync", 22, GTK_ICON_LOOKUP_FORCE_SIZE, nullptr);
  return icon != nullptr ? "mync" : nullptr;
}

// Das Trayicon aus dem Bundle (assets/tray.png in den Flutter-Assets).
static GdkPixbuf* tray_icon_pixbuf() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) return nullptr;
  g_autofree gchar* dir = g_path_get_dirname(exe);
  g_autofree gchar* path =
      g_build_filename(dir, "data", "flutter_assets", "assets", "tray.png", nullptr);
  return gdk_pixbuf_new_from_file(path, nullptr);
}

// Menüpunkt des XEmbed-Trayicons → Befehl an Dart („trayAction“).
static void tray_action(MyApplication* self, const gchar* action) {
  if (self->window_channel == nullptr) return;
  g_autoptr(FlValue) arg = fl_value_new_string(action);
  fl_method_channel_invoke_method(self->window_channel, "trayAction", arg,
                                  nullptr, nullptr, nullptr);
}

static void tray_play_cb(GtkMenuItem*, gpointer user_data) {
  tray_action(MY_APPLICATION(user_data), "play_pause");
}
static void tray_next_cb(GtkMenuItem*, gpointer user_data) {
  tray_action(MY_APPLICATION(user_data), "next");
}
static void tray_stop_cb(GtkMenuItem*, gpointer user_data) {
  tray_action(MY_APPLICATION(user_data), "stop");
}
static void tray_quit_cb(GtkMenuItem*, gpointer user_data) {
  tray_action(MY_APPLICATION(user_data), "quit");
}
static void tray_show_cb(GtkMenuItem*, gpointer user_data) {
  show_window(MY_APPLICATION(user_data));
}

static void tray_activate_cb(GtkStatusIcon*, gpointer user_data) {
  toggle_window(MY_APPLICATION(user_data));
}

// Das Menü des XEmbed-Trayicons; einmal gebaut und behalten (zerstört man
// es bei „deactivate“, ist der Menüpunkt weg, bevor er „activate“ meldet).
static GtkWidget* tray_build_menu(MyApplication* self) {
  GtkWidget* menu = gtk_menu_new();
  GtkWidget* play = gtk_menu_item_new_with_label("Abspielen");
  self->tray_play_item = play;
  struct {
    GtkWidget* item;
    GCallback cb;
  } items[] = {
      {play, G_CALLBACK(tray_play_cb)},
      {gtk_menu_item_new_with_label("Nächster Titel"), G_CALLBACK(tray_next_cb)},
      {gtk_menu_item_new_with_label("Stopp"), G_CALLBACK(tray_stop_cb)},
      {gtk_separator_menu_item_new(), nullptr},
      {gtk_menu_item_new_with_label("mync anzeigen"), G_CALLBACK(tray_show_cb)},
      {gtk_separator_menu_item_new(), nullptr},
      {gtk_menu_item_new_with_label("Beenden"), G_CALLBACK(tray_quit_cb)},
  };
  for (auto& it : items) {
    if (it.cb != nullptr) {
      g_signal_connect(it.item, "activate", it.cb, self);
    }
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), it.item);
  }
  gtk_widget_show_all(menu);
  return menu;
}

static void tray_popup_cb(GtkStatusIcon*, guint, guint, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  gtk_menu_popup_at_pointer(GTK_MENU(self->tray_menu), nullptr);
}

// Legt das XEmbed-Trayicon an (nur unter X11). Gibt zurück, ob es klappt.
static gboolean tray_create_status_icon(MyApplication* self) {
  if (self->status_icon != nullptr) return TRUE;
#ifdef GDK_WINDOWING_X11
  if (!GDK_IS_X11_DISPLAY(gdk_display_get_default())) return FALSE;
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  const gchar* icon_name = tray_icon_name();
  g_autoptr(GdkPixbuf) pixbuf = icon_name == nullptr ? tray_icon_pixbuf() : nullptr;
  if (icon_name != nullptr) {
    self->status_icon = gtk_status_icon_new_from_icon_name(icon_name);
  } else if (pixbuf != nullptr) {
    self->status_icon = gtk_status_icon_new_from_pixbuf(pixbuf);
  } else {
    self->status_icon = gtk_status_icon_new_from_icon_name("audio-x-generic");
  }
  gtk_status_icon_set_title(self->status_icon, "mync");
  gtk_status_icon_set_tooltip_text(self->status_icon, "mync");
  gtk_status_icon_set_visible(self->status_icon, TRUE);
  G_GNUC_END_IGNORE_DEPRECATIONS
  g_signal_connect(self->status_icon, "activate", G_CALLBACK(tray_activate_cb), self);
  g_signal_connect(self->status_icon, "popup-menu", G_CALLBACK(tray_popup_cb), self);
  self->tray_menu = GTK_WIDGET(g_object_ref_sink(tray_build_menu(self)));
  return TRUE;
#else
  return FALSE;
#endif
}

// Stand für das XEmbed-Trayicon: {"playing": bool, "tooltip": String}
static void tray_update_status_icon(MyApplication* self, FlValue* args) {
  if (self->status_icon == nullptr || args == nullptr ||
      fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return;
  }
  FlValue* playing = fl_value_lookup_string(args, "playing");
  FlValue* tooltip = fl_value_lookup_string(args, "tooltip");
  const gchar* label =
      playing != nullptr && fl_value_get_type(playing) == FL_VALUE_TYPE_BOOL &&
              fl_value_get_bool(playing)
          ? "Pause"
          : "Abspielen";
  if (self->tray_play_item != nullptr) {
    gtk_menu_item_set_label(GTK_MENU_ITEM(self->tray_play_item), label);
  }
  if (tooltip != nullptr && fl_value_get_type(tooltip) == FL_VALUE_TYPE_STRING) {
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    gtk_status_icon_set_tooltip_text(self->status_icon, fl_value_get_string(tooltip));
    G_GNUC_END_IGNORE_DEPRECATIONS
  }
}

// Kanal „mync/window“: kompaktes Mini-Player-Fenster (immer im Vordergrund),
// Verstecken in den Tray und das XEmbed-Trayicon.
static void window_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* name = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(name, "setMini") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    gboolean mini = args != nullptr &&
                    fl_value_get_type(args) == FL_VALUE_TYPE_BOOL &&
                    fl_value_get_bool(args);
    if (mini && !self->mini) {
      gtk_window_get_size(self->window, &self->saved_width,
                          &self->saved_height);
      gtk_window_unmaximize(self->window);
      gtk_window_resize(self->window, 380, 156);
      gtk_window_set_keep_above(self->window, TRUE);
    } else if (!mini && self->mini) {
      gtk_window_set_keep_above(self->window, FALSE);
      gtk_window_resize(self->window, self->saved_width > 0 ? self->saved_width : 1280,
                        self->saved_height > 0 ? self->saved_height : 720);
    }
    self->mini = mini;
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (g_strcmp0(name, "x11Window") == 0) {
    // X11-Fensternummer (0 = keine, z. B. unter Wayland) – für Fenster-
    // manager wie i3, die das Fenster per IPC statt über GTK verwalten
    gint64 xid = 0;
#ifdef GDK_WINDOWING_X11
    GdkWindow* w = gtk_widget_get_window(GTK_WIDGET(self->window));
    if (w != nullptr && GDK_IS_X11_WINDOW(w)) {
      xid = static_cast<gint64>(gdk_x11_window_get_xid(w));
    }
#endif
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(fl_value_new_int(xid)));
  } else if (g_strcmp0(name, "hide") == 0) {
    hide_window(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(name, "show") == 0) {
    show_window(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(name, "toggle") == 0) {
    toggle_window(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(name, "iconName") == 0) {
    // leer = nicht im Icon-Thema, Dart schickt dann das PNG als Pixmap
    const gchar* icon_name = tray_icon_name();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_string(icon_name != nullptr ? icon_name : "")));
  } else if (g_strcmp0(name, "statusIcon") == 0) {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_bool(tray_create_status_icon(self))));
  } else if (g_strcmp0(name, "statusIconUpdate") == 0) {
    tray_update_status_icon(self, fl_method_call_get_args(call));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

// Aktion „command-line“: Ein weiterer Start mit Optionen (z. B. `mync --cd`)
// reicht seine Kommandozeile über D-Bus hierher; Dart wertet sie aus
// (lib/cli.dart).
static void command_line_cb(GSimpleAction*, GVariant* parameter,
                            gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->window_channel == nullptr || parameter == nullptr) return;
  g_autoptr(FlValue) args = fl_value_new_list();
  g_autofree const gchar** strv = g_variant_get_strv(parameter, nullptr);
  for (const gchar** a = strv; a != nullptr && *a != nullptr; a++) {
    fl_value_append_take(args, fl_value_new_string(*a));
  }
  fl_method_channel_invoke_method(self->window_channel, "commandLine", args,
                                  nullptr, nullptr, nullptr);
}

static const gchar kUsage[] =
    "Aufruf: mync [OPTION …]\n"
    "\n"
    "  --cd [GERÄT]     Audio-CD abspielen (ohne GERÄT: das erste Laufwerk\n"
    "                   mit Audio-CD, z. B. /dev/sr0)\n"
    "  --track N        bei Track N beginnen (mit --cd)\n"
    "  cdda://GERÄT#N   Audio-CD als Adresse, z. B. cdda:///dev/sr0#3\n"
    "  -h, --help       diese Hilfe\n"
    "\n"
    "Läuft mync schon, übernimmt das laufende Programm den Befehl.\n";

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  // Nur eine Instanz: ein weiterer Start landet hier im laufenden mync und
  // holt das (evtl. in den Tray versteckte) Fenster nach vorn.
  if (self->window != nullptr) {
    show_window(self);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "mync");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "mync");
  }

  gtk_window_set_default_size(window, 1280, 720);
  // Fenstersymbol aus dem Icon-Thema (PKGBUILD installiert hicolor/…/mync.svg)
  gtk_window_set_icon_name(window, "mync");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  self->window = window;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "mync/window",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel,
                                            window_method_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  for (gchar** a = self->dart_entrypoint_arguments; *a != nullptr; a++) {
    if (g_strcmp0(*a, "--help") == 0 || g_strcmp0(*a, "-h") == 0) {
      fputs(kUsage, stdout);
      *exit_status = 0;
      return TRUE;
    }
  }

  // Ohne Session-D-Bus lässt sich die Einzelinstanz nicht prüfen – dann
  // eben ohne, statt gar nicht zu starten.
  g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (bus == nullptr) {
    g_application_set_flags(application, G_APPLICATION_NON_UNIQUE);
  } else if (g_getenv("MYNC_RESTART") != nullptr) {
    // Neustart nach einem Update: die alte Instanz beendet sich gerade.
    // Bis zu 10 s warten, bis sie den Namen freigibt – sonst würde dieser
    // Start nur sie aktivieren und mit ihr verschwinden.
    const gchar* id = g_application_get_application_id(application);
    for (int i = 0; i < 100; i++) {
      g_autoptr(GVariant) r = g_dbus_connection_call_sync(
          bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
          "org.freedesktop.DBus", "NameHasOwner", g_variant_new("(s)", id),
          G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, nullptr);
      gboolean owned = FALSE;
      if (r != nullptr) g_variant_get(r, "(b)", &owned);
      if (!owned) break;
      usleep(100 * 1000);
    }
    g_unsetenv("MYNC_RESTART");
  }

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  // mync läuft schon: Optionen dorthin weiterreichen statt nur das Fenster
  // zu zeigen (das Fenster bleibt dann, wo es ist, z. B. im Tray)
  if (g_application_get_is_remote(application) &&
      g_strv_length(self->dart_entrypoint_arguments) > 0) {
    g_action_group_activate_action(
        G_ACTION_GROUP(application), "command-line",
        g_variant_new_strv(self->dart_entrypoint_arguments, -1));
    GDBusConnection* conn = g_application_get_dbus_connection(application);
    if (conn != nullptr) g_dbus_connection_flush_sync(conn, nullptr, nullptr);
    *exit_status = 0;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);

  // läuft nur in der ersten Instanz; weitere Starts rufen sie über D-Bus auf
  g_autoptr(GSimpleAction) action =
      g_simple_action_new("command-line", G_VARIANT_TYPE_STRING_ARRAY);
  g_signal_connect(action, "activate", G_CALLBACK(command_line_cb), self);
  g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(action));
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->window_channel);
  g_clear_object(&self->status_icon);
  if (self->tray_menu != nullptr) {
    gtk_widget_destroy(self->tray_menu);
    g_clear_object(&self->tray_menu);
  }
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  // Nur eine Instanz pro Sitzung (über den D-Bus-Namen der Anwendungs-ID).
  // Entwicklungsbuilds (`flutter run`) bekommen eine eigene ID, damit sie
  // neben dem installierten mync starten.
#ifdef NDEBUG
  const gchar* unique_id = APPLICATION_ID;
#else
  const gchar* unique_id = APPLICATION_ID ".debug";
#endif
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", unique_id, "flags",
                                     static_cast<GApplicationFlags>(0), nullptr));
}
