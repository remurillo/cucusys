#include "my_application.h"

#include <climits>
#include <cstring>
#include <dlfcn.h>
#include <string>
#include <unistd.h>

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  gboolean start_minimized;
  gboolean start_maximized;
  gboolean start_normal;
};

static GtkCssProvider* titlebar_css = nullptr;
static FlMethodChannel* window_channel = nullptr;
static GtkWindow* main_window = nullptr;
static FlView* flutter_view = nullptr;
static gboolean close_to_background = TRUE;
static gboolean force_quit = FALSE;

// --- Ayatana / AppIndicator dynamic bindings ---
typedef void* (*FnAppIndicatorNew)(const char* id, const char* icon_name, int category);
typedef void* (*FnAppIndicatorNewWithPath)(const char* id, const char* icon_name, int category, const char* icon_theme_path);
typedef void (*FnAppIndicatorSetStatus)(void* self, int status);
typedef void (*FnAppIndicatorSetIconFull)(void* self, const char* icon_name, const char* icon_desc);
typedef void (*FnAppIndicatorSetIconThemePath)(void* self, const char* icon_theme_path);
typedef void (*FnAppIndicatorSetMenu)(void* self, GtkMenu* menu);
typedef void (*FnAppIndicatorSetTitle)(void* self, const char* title);
typedef void (*FnAppIndicatorSetLabel)(void* self, const char* label, const char* guide);

static void* lib_appindicator = nullptr;
static FnAppIndicatorNew fn_indicator_new = nullptr;
static FnAppIndicatorNewWithPath fn_indicator_new_with_path = nullptr;
static FnAppIndicatorSetStatus fn_indicator_set_status = nullptr;
static FnAppIndicatorSetIconFull fn_indicator_set_icon_full = nullptr;
static FnAppIndicatorSetIconThemePath fn_indicator_set_icon_theme_path = nullptr;
static FnAppIndicatorSetMenu fn_indicator_set_menu = nullptr;
static FnAppIndicatorSetTitle fn_indicator_set_title = nullptr;
static FnAppIndicatorSetLabel fn_indicator_set_label = nullptr;

static void* tray_indicator = nullptr;
static GtkStatusIcon* fallback_tray_icon = nullptr;
static GtkWidget* tray_menu = nullptr;
static GtkWidget* tray_item_status = nullptr;
static gchar* tray_theme_path = nullptr;
static std::string current_tray_status = "ok";
static std::string current_tray_tooltip = "CucuSys · Monitor activo";
static std::string current_tray_label = "";
static GDBusConnection* dock_dbus_conn = nullptr;

// Emite com.canonical.Unity.LauncherEntry.Update en el bus de sesión para que
// Ubuntu Dock (Dash-to-Dock) / KDE Plasma muestren el contador numérico en el icono.
static void emit_dock_badge_for_uri(GDBusConnection* conn,
                                    const gchar* app_uri,
                                    gint64 count,
                                    gboolean urgent) {
  GVariantBuilder props;
  g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&props, "{sv}", "count", g_variant_new_int64(count));
  g_variant_builder_add(&props, "{sv}", "count-visible",
                        g_variant_new_boolean(count > 0));
  g_variant_builder_add(&props, "{sv}", "urgent",
                        g_variant_new_boolean(urgent));

  GVariant* params = g_variant_new("(sa{sv})", app_uri, &props);
  g_autoptr(GError) err = nullptr;
  g_dbus_connection_emit_signal(
      conn,
      nullptr,
      "/com/cucusys/cucusys/launcher",
      "com.canonical.Unity.LauncherEntry",
      "Update",
      params,
      &err);
  if (err != nullptr) {
    g_warning("CucuSys: fallo al emitir badge del dock (%s): %s",
              app_uri, err->message);
  }
}

static void update_dock_badge(gint64 count, gboolean urgent) {
  if (count < 0) count = 0;

  GDBusConnection* conn = nullptr;
  GApplication* app = g_application_get_default();
  if (app != nullptr) {
    conn = g_application_get_dbus_connection(app);
  }
  if (conn == nullptr) {
    if (dock_dbus_conn == nullptr) {
      g_autoptr(GError) err = nullptr;
      dock_dbus_conn = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
      if (err != nullptr) {
        g_warning("CucuSys: no se pudo abrir bus D-Bus de sesión: %s",
                  err->message);
        return;
      }
    }
    conn = dock_dbus_conn;
  }
  if (conn == nullptr || g_dbus_connection_is_closed(conn)) return;

  emit_dock_badge_for_uri(conn, "application://cucusys.desktop", count, urgent);
  emit_dock_badge_for_uri(conn, "application://com.cucusys.cucusys.desktop",
                          count, urgent);
  g_dbus_connection_flush(conn, nullptr, nullptr, nullptr);
}

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static gchar* window_state_path() {
  return g_build_filename(g_get_user_data_dir(), APPLICATION_ID, "window.ini",
                          nullptr);
}

static void save_window_state(GtkWindow* window) {
  GdkWindow* gdk = gtk_widget_get_window(GTK_WIDGET(window));
  if (gdk == nullptr) return;
  GdkWindowState st = gdk_window_get_state(gdk);
  if (st & GDK_WINDOW_STATE_ICONIFIED) return;
  gboolean maximized = (st & GDK_WINDOW_STATE_MAXIMIZED) != 0;

  g_autoptr(GKeyFile) kf = g_key_file_new();
  g_autofree gchar* path = window_state_path();
  g_key_file_load_from_file(kf, path, G_KEY_FILE_NONE, nullptr);
  g_key_file_set_boolean(kf, "window", "maximized", maximized);
  if (!maximized) {
    gint w, h;
    gtk_window_get_size(window, &w, &h);
    if (w >= 640 && h >= 480) {
      g_key_file_set_integer(kf, "window", "width", w);
      g_key_file_set_integer(kf, "window", "height", h);
    }
  }
  g_autofree gchar* dir = g_path_get_dirname(path);
  g_mkdir_with_parents(dir, 0700);
  g_key_file_save_to_file(kf, path, nullptr);
}

static void save_startup_mode(const gchar* mode) {
  g_autoptr(GKeyFile) kf = g_key_file_new();
  g_autofree gchar* path = window_state_path();
  g_key_file_load_from_file(kf, path, G_KEY_FILE_NONE, nullptr);
  g_key_file_set_string(kf, "window", "startup_mode", mode);
  g_autofree gchar* dir = g_path_get_dirname(path);
  g_mkdir_with_parents(dir, 0700);
  g_key_file_save_to_file(kf, path, nullptr);
}

static void queue_resize_recursive(GtkWidget* widget, gpointer) {
  gtk_widget_queue_resize(widget);
  if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget), queue_resize_recursive, nullptr);
  }
}

static gboolean refresh_flutter_surface_cb(gpointer) {
  if (flutter_view != nullptr) {
    queue_resize_recursive(GTK_WIDGET(flutter_view), nullptr);
    gtk_widget_queue_draw(GTK_WIDGET(flutter_view));
  }
  return G_SOURCE_REMOVE;
}

static gboolean window_map_event_cb(GtkWidget*, GdkEvent*, gpointer) {
  g_idle_add(refresh_flutter_surface_cb, nullptr);
  g_timeout_add(120, refresh_flutter_surface_cb, nullptr);
  return FALSE;
}

static void show_and_present_window() {
  if (main_window == nullptr) return;
  gtk_window_set_skip_taskbar_hint(main_window, FALSE);
  gtk_window_set_skip_pager_hint(main_window, FALSE);
  gtk_widget_show_all(GTK_WIDGET(main_window));
  gtk_window_deiconify(main_window);
  gtk_window_present(main_window);
  if (flutter_view != nullptr) {
    gtk_widget_show(GTK_WIDGET(flutter_view));
    gtk_widget_queue_draw(GTK_WIDGET(flutter_view));
  }
  gtk_widget_queue_draw(GTK_WIDGET(main_window));
}

static gboolean delete_event_cb(GtkWidget* widget, GdkEvent*, gpointer) {
  save_window_state(GTK_WINDOW(widget));
  if (close_to_background && !force_quit) {
    gtk_widget_hide(widget);
    return TRUE;
  }
  g_application_quit(G_APPLICATION(g_application_get_default()));
  return FALSE;
}

static void on_tray_open_clicked(GtkMenuItem*, gpointer) {
  show_and_present_window();
}

static void on_tray_refresh_clicked(GtkMenuItem*, gpointer) {
  if (window_channel != nullptr) {
    fl_method_channel_invoke_method(window_channel, "onTrayRefreshRequested",
                                    nullptr, nullptr, nullptr, nullptr);
  }
}

static void on_tray_quit_clicked(GtkMenuItem*, gpointer) {
  force_quit = TRUE;
  update_dock_badge(0, FALSE);
  if (main_window != nullptr) {
    save_window_state(main_window);
    gtk_widget_destroy(GTK_WIDGET(main_window));
  }
  g_application_quit(G_APPLICATION(g_application_get_default()));
}

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"

static void on_status_icon_activate(GtkStatusIcon*, gpointer) {
  if (main_window == nullptr) return;
  GdkWindow* gdk = gtk_widget_get_window(GTK_WIDGET(main_window));
  gboolean is_iconified =
      gdk != nullptr && (gdk_window_get_state(gdk) & GDK_WINDOW_STATE_ICONIFIED) != 0;
  if (is_iconified || !gtk_widget_get_visible(GTK_WIDGET(main_window))) {
    show_and_present_window();
  } else {
    gtk_widget_hide(GTK_WIDGET(main_window));
  }
}

static void on_status_icon_popup_menu(GtkStatusIcon*, guint, guint,
                                      gpointer user_data) {
  gtk_menu_popup_at_pointer(GTK_MENU(user_data), nullptr);
}

#pragma GCC diagnostic pop

static GtkWidget* create_tray_menu() {
  GtkWidget* menu = gtk_menu_new();

  GtkWidget* item_status = gtk_menu_item_new_with_label("CucuSys · Activo");
  tray_item_status = item_status;
  gtk_widget_set_sensitive(item_status, FALSE);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item_status);

  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());

  GtkWidget* item_open = gtk_menu_item_new_with_label("Abrir CucuSys");
  g_signal_connect(item_open, "activate", G_CALLBACK(on_tray_open_clicked), nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item_open);

  GtkWidget* item_refresh = gtk_menu_item_new_with_label("Refrescar servidores");
  g_signal_connect(item_refresh, "activate", G_CALLBACK(on_tray_refresh_clicked), nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item_refresh);

  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());

  GtkWidget* item_quit = gtk_menu_item_new_with_label("Salir completamente");
  g_signal_connect(item_quit, "activate", G_CALLBACK(on_tray_quit_clicked), nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item_quit);

  gtk_widget_show_all(menu);
  return menu;
}

static gchar* find_tray_icon_file(const gchar* icon_name) {
  g_autofree gchar* png_name = g_strdup_printf("%s.png", icon_name);
  g_autofree gchar* png24_name = g_strdup_printf("%s-24.png", icon_name);
  if (tray_theme_path != nullptr) {
    gchar* p1 = g_build_filename(tray_theme_path, png_name, nullptr);
    if (g_file_test(p1, G_FILE_TEST_EXISTS)) return p1;
    g_free(p1);
    gchar* p2 = g_build_filename(tray_theme_path, png24_name, nullptr);
    if (g_file_test(p2, G_FILE_TEST_EXISTS)) return p2;
    g_free(p2);
  }
  gchar* opt_p = g_strdup_printf(
      "/opt/cucusys/data/flutter_assets/assets/tray/%s.png", icon_name);
  if (g_file_test(opt_p, G_FILE_TEST_EXISTS)) return opt_p;
  g_free(opt_p);
  return nullptr;
}

static void update_tray(const gchar* status, const gchar* tooltip,
                        const gchar* label, gint64 count) {
  if (status != nullptr && strlen(status) > 0) current_tray_status = status;
  if (tooltip != nullptr && strlen(tooltip) > 0) current_tray_tooltip = tooltip;
  current_tray_label = (label != nullptr) ? label : "";
  if (count < 0) {
    count = (!current_tray_label.empty())
                ? g_ascii_strtoll(current_tray_label.c_str(), nullptr, 10)
                : 0;
  }

  const gchar* icon_name = "cucusys-tray-ok";
  if (current_tray_status == "alert") {
    icon_name = "cucusys-tray-alert";
  } else if (current_tray_status == "warn") {
    icon_name = "cucusys-tray-warn";
  }

  if (tray_item_status != nullptr) {
    gtk_menu_item_set_label(GTK_MENU_ITEM(tray_item_status),
                            current_tray_tooltip.c_str());
  }

  if (tray_indicator != nullptr && fn_indicator_set_icon_full != nullptr) {
    fn_indicator_set_icon_full(tray_indicator, icon_name,
                               current_tray_tooltip.c_str());
    if (fn_indicator_set_title != nullptr) {
      fn_indicator_set_title(tray_indicator, current_tray_tooltip.c_str());
    }
    if (fn_indicator_set_label != nullptr) {
      fn_indicator_set_label(tray_indicator, current_tray_label.c_str(), "99");
    }
    if (fn_indicator_set_status != nullptr) {
      fn_indicator_set_status(tray_indicator, 1 /* ACTIVE */);
    }
  }

  // Actualizar el contador numérico del icono en el dock izquierdo (Ubuntu Dock / KDE)
  update_dock_badge(count, current_tray_status == "alert");

  // Actualizar también el icono de la ventana cuando hay avisos
  if (main_window != nullptr) {
    g_autofree gchar* win_icon = find_tray_icon_file(icon_name);
    if (win_icon != nullptr) {
      gtk_window_set_icon_from_file(main_window, win_icon, nullptr);
    }
    gtk_window_set_urgency_hint(main_window, current_tray_status == "alert");
  }

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
  if (fallback_tray_icon != nullptr) {
    g_autofree gchar* file_path = find_tray_icon_file(icon_name);
    if (file_path != nullptr) {
      gtk_status_icon_set_from_file(fallback_tray_icon, file_path);
    } else {
      gtk_status_icon_set_from_icon_name(fallback_tray_icon, icon_name);
    }
    gtk_status_icon_set_tooltip_text(fallback_tray_icon,
                                     current_tray_tooltip.c_str());
  }
#pragma GCC diagnostic pop
}

static void setup_system_tray() {
  if (tray_indicator != nullptr || fallback_tray_icon != nullptr) return;

  char exe_path[PATH_MAX];
  ssize_t len = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
  if (len != -1) {
    exe_path[len] = '\0';
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    gchar* cand1 = g_build_filename(exe_dir, "data", "flutter_assets", "assets",
                                    "tray", nullptr);
    if (g_file_test(cand1, G_FILE_TEST_IS_DIR)) {
      tray_theme_path = cand1;
    } else {
      g_free(cand1);
    }
  }
  if (tray_theme_path == nullptr) {
    const gchar* cand2 = "/opt/cucusys/data/flutter_assets/assets/tray";
    if (g_file_test(cand2, G_FILE_TEST_IS_DIR)) {
      tray_theme_path = g_strdup(cand2);
    }
  }
  if (tray_theme_path != nullptr) {
    gtk_icon_theme_append_search_path(gtk_icon_theme_get_default(),
                                      tray_theme_path);
  }

  lib_appindicator = dlopen("libayatana-appindicator3.so.1", RTLD_LAZY);
  if (lib_appindicator == nullptr) {
    lib_appindicator = dlopen("libappindicator3.so.1", RTLD_LAZY);
  }

  if (lib_appindicator != nullptr) {
    fn_indicator_new =
        (FnAppIndicatorNew)dlsym(lib_appindicator, "app_indicator_new");
    fn_indicator_new_with_path = (FnAppIndicatorNewWithPath)dlsym(
        lib_appindicator, "app_indicator_new_with_path");
    fn_indicator_set_status = (FnAppIndicatorSetStatus)dlsym(
        lib_appindicator, "app_indicator_set_status");
    fn_indicator_set_icon_full = (FnAppIndicatorSetIconFull)dlsym(
        lib_appindicator, "app_indicator_set_icon_full");
    fn_indicator_set_icon_theme_path = (FnAppIndicatorSetIconThemePath)dlsym(
        lib_appindicator, "app_indicator_set_icon_theme_path");
    fn_indicator_set_menu = (FnAppIndicatorSetMenu)dlsym(
        lib_appindicator, "app_indicator_set_menu");
    fn_indicator_set_title = (FnAppIndicatorSetTitle)dlsym(
        lib_appindicator, "app_indicator_set_title");
    fn_indicator_set_label = (FnAppIndicatorSetLabel)dlsym(
        lib_appindicator, "app_indicator_set_label");
  }

  tray_menu = create_tray_menu();

  if (fn_indicator_new != nullptr && fn_indicator_set_menu != nullptr) {
    if (fn_indicator_new_with_path != nullptr && tray_theme_path != nullptr) {
      tray_indicator = fn_indicator_new_with_path(
          "cucusys", "cucusys-tray-ok", 0, tray_theme_path);
    } else {
      tray_indicator = fn_indicator_new("cucusys", "cucusys-tray-ok", 0);
    }
    if (tray_indicator != nullptr) {
      if (fn_indicator_set_icon_theme_path != nullptr &&
          tray_theme_path != nullptr) {
        fn_indicator_set_icon_theme_path(tray_indicator, tray_theme_path);
      }
      fn_indicator_set_menu(tray_indicator, GTK_MENU(tray_menu));
      fn_indicator_set_status(tray_indicator, 1 /* ACTIVE */);
      if (fn_indicator_set_title != nullptr) {
        fn_indicator_set_title(tray_indicator, current_tray_tooltip.c_str());
      }
    }
  }

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
  if (tray_indicator == nullptr) {
    g_autofree gchar* icon_file = find_tray_icon_file("cucusys-tray-ok");
    if (icon_file != nullptr) {
      fallback_tray_icon = gtk_status_icon_new_from_file(icon_file);
    } else {
      fallback_tray_icon = gtk_status_icon_new_from_icon_name("cucusys");
    }
    gtk_status_icon_set_tooltip_text(fallback_tray_icon,
                                     current_tray_tooltip.c_str());
    gtk_status_icon_set_visible(fallback_tray_icon, TRUE);
    g_signal_connect(fallback_tray_icon, "activate",
                     G_CALLBACK(on_status_icon_activate), nullptr);
    g_signal_connect(fallback_tray_icon, "popup-menu",
                     G_CALLBACK(on_status_icon_popup_menu), tray_menu);
  }
#pragma GCC diagnostic pop
}

static void apply_titlebar(const gchar* bg, const gchar* fg, gboolean dark) {
  g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme",
               dark, nullptr);
  if (titlebar_css == nullptr) return;
  g_autofree gchar* css = g_strdup_printf(
      "headerbar, headerbar:backdrop, .titlebar, .titlebar:backdrop {"
      " background: %s; background-image: none; color: %s;"
      " border: none; box-shadow: none; min-height: 34px; }"
      "headerbar .title, headerbar:backdrop .title { color: %s; font-weight: 600; }"
      "headerbar button, headerbar button:backdrop { color: %s; }",
      bg, fg, fg, fg);
  gtk_css_provider_load_from_data(titlebar_css, css, -1, nullptr);
}

static void window_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                             gpointer user_data) {
  const gchar* name = fl_method_call_get_name(call);
  if (strcmp(name, "setTitleBar") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* bg = fl_value_lookup_string(args, "bg");
      FlValue* fg = fl_value_lookup_string(args, "fg");
      FlValue* dark = fl_value_lookup_string(args, "dark");
      if (bg != nullptr && fg != nullptr && dark != nullptr) {
        apply_titlebar(fl_value_get_string(bg), fl_value_get_string(fg),
                       fl_value_get_bool(dark));
      }
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (strcmp(name, "setCloseToBackground") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      close_to_background = fl_value_get_bool(args);
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (strcmp(name, "setStartupWindowMode") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_STRING) {
      save_startup_mode(fl_value_get_string(args));
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (strcmp(name, "setTrayStatus") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* st = fl_value_lookup_string(args, "status");
      FlValue* tt = fl_value_lookup_string(args, "tooltip");
      FlValue* lb = fl_value_lookup_string(args, "label");
      FlValue* cnt = fl_value_lookup_string(args, "count");
      gint64 parsed_count = -1;
      if (cnt != nullptr && fl_value_get_type(cnt) == FL_VALUE_TYPE_INT) {
        parsed_count = fl_value_get_int(cnt);
      }
      update_tray(
          (st != nullptr && fl_value_get_type(st) == FL_VALUE_TYPE_STRING)
              ? fl_value_get_string(st)
              : "ok",
          (tt != nullptr && fl_value_get_type(tt) == FL_VALUE_TYPE_STRING)
              ? fl_value_get_string(tt)
              : "CucuSys",
          (lb != nullptr && fl_value_get_type(lb) == FL_VALUE_TYPE_STRING)
              ? fl_value_get_string(lb)
              : "",
          parsed_count);
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (strcmp(name, "sendNotification") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* title = fl_value_lookup_string(args, "title");
      FlValue* body = fl_value_lookup_string(args, "body");
      FlValue* urgent = fl_value_lookup_string(args, "urgent");
      if (title != nullptr && fl_value_get_type(title) == FL_VALUE_TYPE_STRING) {
        g_autoptr(GNotification) notif =
            g_notification_new(fl_value_get_string(title));
        if (body != nullptr && fl_value_get_type(body) == FL_VALUE_TYPE_STRING) {
          g_notification_set_body(notif, fl_value_get_string(body));
        }
        g_autoptr(GIcon) icon = g_themed_icon_new("cucusys");
        g_notification_set_icon(notif, icon);
        if (urgent != nullptr && fl_value_get_type(urgent) == FL_VALUE_TYPE_BOOL &&
            fl_value_get_bool(urgent)) {
          g_notification_set_priority(notif, G_NOTIFICATION_PRIORITY_URGENT);
        }
        g_application_send_notification(g_application_get_default(),
                                        "cucusys-alert", notif);
      }
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (strcmp(name, "pickFile") == 0) {
    const gchar* title = "Seleccionar archivo";
    const gchar* filter_name = "Archivos JSON (*.json)";
    const gchar* pattern = "*.json";
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* t = fl_value_lookup_string(args, "title");
      FlValue* fn = fl_value_lookup_string(args, "filterName");
      FlValue* pat = fl_value_lookup_string(args, "pattern");
      if (t != nullptr && fl_value_get_type(t) == FL_VALUE_TYPE_STRING) {
        title = fl_value_get_string(t);
      }
      if (fn != nullptr && fl_value_get_type(fn) == FL_VALUE_TYPE_STRING) {
        filter_name = fl_value_get_string(fn);
      }
      if (pat != nullptr && fl_value_get_type(pat) == FL_VALUE_TYPE_STRING) {
        pattern = fl_value_get_string(pat);
      }
    }

    GtkFileChooserNative* native = gtk_file_chooser_native_new(
        title, main_window, GTK_FILE_CHOOSER_ACTION_OPEN, "_Abrir", "_Cancelar");
    GtkFileChooser* chooser = GTK_FILE_CHOOSER(native);
    const gchar* home = g_get_home_dir();
    if (home != nullptr) {
      gtk_file_chooser_set_current_folder(chooser, home);
    }
    GtkFileFilter* json_filter = gtk_file_filter_new();
    gtk_file_filter_set_name(json_filter, filter_name);
    gtk_file_filter_add_pattern(json_filter, pattern);
    gtk_file_chooser_add_filter(chooser, json_filter);

    GtkFileFilter* all_filter = gtk_file_filter_new();
    gtk_file_filter_set_name(all_filter, "Todos los archivos");
    gtk_file_filter_add_pattern(all_filter, "*");
    gtk_file_chooser_add_filter(chooser, all_filter);

    gint res = gtk_native_dialog_run(GTK_NATIVE_DIALOG(native));
    g_autoptr(FlValue) result = nullptr;
    if (res == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* filename = gtk_file_chooser_get_filename(chooser);
      if (filename != nullptr) {
        result = fl_value_new_string(filename);
      }
    }
    g_object_unref(native);
    fl_method_call_respond_success(call, result, nullptr);
  } else if (strcmp(name, "saveFile") == 0) {
    const gchar* title = "Guardar archivo";
    const gchar* suggested_name = "cucusys_servers_export.json";
    const gchar* filter_name = "Archivos JSON (*.json)";
    const gchar* pattern = "*.json";
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* t = fl_value_lookup_string(args, "title");
      FlValue* sn = fl_value_lookup_string(args, "suggestedName");
      FlValue* fn = fl_value_lookup_string(args, "filterName");
      FlValue* pat = fl_value_lookup_string(args, "pattern");
      if (t != nullptr && fl_value_get_type(t) == FL_VALUE_TYPE_STRING) {
        title = fl_value_get_string(t);
      }
      if (sn != nullptr && fl_value_get_type(sn) == FL_VALUE_TYPE_STRING) {
        suggested_name = fl_value_get_string(sn);
      }
      if (fn != nullptr && fl_value_get_type(fn) == FL_VALUE_TYPE_STRING) {
        filter_name = fl_value_get_string(fn);
      }
      if (pat != nullptr && fl_value_get_type(pat) == FL_VALUE_TYPE_STRING) {
        pattern = fl_value_get_string(pat);
      }
    }

    GtkFileChooserNative* native = gtk_file_chooser_native_new(
        title, main_window, GTK_FILE_CHOOSER_ACTION_SAVE, "_Guardar", "_Cancelar");
    GtkFileChooser* chooser = GTK_FILE_CHOOSER(native);
    gtk_file_chooser_set_do_overwrite_confirmation(chooser, TRUE);
    gtk_file_chooser_set_current_name(chooser, suggested_name);
    const gchar* home = g_get_home_dir();
    if (home != nullptr) {
      gtk_file_chooser_set_current_folder(chooser, home);
    }
    GtkFileFilter* json_filter = gtk_file_filter_new();
    gtk_file_filter_set_name(json_filter, filter_name);
    gtk_file_filter_add_pattern(json_filter, pattern);
    gtk_file_chooser_add_filter(chooser, json_filter);

    gint res = gtk_native_dialog_run(GTK_NATIVE_DIALOG(native));
    g_autoptr(FlValue) result = nullptr;
    if (res == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* filename = gtk_file_chooser_get_filename(chooser);
      if (filename != nullptr) {
        result = fl_value_new_string(filename);
      }
    }
    g_object_unref(native);
    fl_method_call_respond_success(call, result, nullptr);
  } else if (strcmp(name, "quitApp") == 0) {
    on_tray_quit_clicked(nullptr, nullptr);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

static void first_frame_cb(MyApplication* self, FlView* view) {
  GtkWidget* top = gtk_widget_get_toplevel(GTK_WIDGET(view));
  if (!self->start_minimized) {
    gtk_widget_show(top);
  }
}

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // Instancia única: si ya está abierta en segundo plano, traer al frente
  if (self->window != nullptr) {
    show_and_present_window();
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  main_window = window;

  // Leer tamaño y modo de inicio guardados
  {
    g_autoptr(GKeyFile) kf = g_key_file_new();
    g_autofree gchar* path = window_state_path();
    gint w = 1400, h = 860;
    gboolean saved_maximized = FALSE;
    g_autofree gchar* saved_mode = nullptr;
    if (g_key_file_load_from_file(kf, path, G_KEY_FILE_NONE, nullptr)) {
      gint kw = g_key_file_get_integer(kf, "window", "width", nullptr);
      gint kh = g_key_file_get_integer(kf, "window", "height", nullptr);
      if (kw >= 640 && kh >= 480) {
        w = kw;
        h = kh;
      }
      saved_maximized =
          g_key_file_get_boolean(kf, "window", "maximized", nullptr);
      saved_mode = g_key_file_get_string(kf, "window", "startup_mode", nullptr);
    }

    if (!self->start_minimized && !self->start_maximized &&
        !self->start_normal && saved_mode != nullptr) {
      if (g_strcmp0(saved_mode, "minimized") == 0) {
        self->start_minimized = TRUE;
      } else if (g_strcmp0(saved_mode, "maximized") == 0) {
        self->start_maximized = TRUE;
      } else if (g_strcmp0(saved_mode, "remember") == 0 && saved_maximized) {
        self->start_maximized = TRUE;
      }
    }

    gtk_window_set_default_size(window, w, h);
    if (self->start_maximized && !self->start_minimized) {
      gtk_window_maximize(window);
    }
  }

  g_signal_connect(window, "delete-event", G_CALLBACK(delete_event_cb), nullptr);
  g_signal_connect(window, "map-event", G_CALLBACK(window_map_event_cb), nullptr);

  titlebar_css = gtk_css_provider_new();
  gtk_style_context_add_provider_for_screen(
      gdk_screen_get_default(), GTK_STYLE_PROVIDER(titlebar_css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  apply_titlebar("#080A0F", "#E2E8F0", TRUE);

  GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  gtk_widget_show(GTK_WIDGET(header_bar));
  gtk_header_bar_set_title(header_bar, "CucuSys");
  gtk_header_bar_set_show_close_button(header_bar, TRUE);
  gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "CucuSys");
  gtk_window_set_default_icon_name("cucusys");
  if (g_file_test("/usr/share/icons/hicolor/256x256/apps/cucusys.png",
                  G_FILE_TEST_EXISTS)) {
    gtk_window_set_icon_from_file(
        window, "/usr/share/icons/hicolor/256x256/apps/cucusys.png", nullptr);
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  flutter_view = view;
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#080A0F");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "cucusys/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(window_channel, window_method_cb,
                                            nullptr, nullptr);

  setup_system_tray();

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  for (gchar** a = *arguments + 1; *a != nullptr; a++) {
    if (g_strcmp0(*a, "--minimized") == 0) self->start_minimized = TRUE;
    if (g_strcmp0(*a, "--maximized") == 0) self->start_maximized = TRUE;
    if (g_strcmp0(*a, "--normal") == 0) self->start_normal = TRUE;
  }

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
  g_application_hold(application);
}

static void my_application_shutdown(GApplication* application) {
  update_dock_badge(0, FALSE);
  g_clear_object(&dock_dbus_conn);
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  flutter_view = nullptr;
  main_window = nullptr;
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
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_DEFAULT_FLAGS, nullptr));
}
