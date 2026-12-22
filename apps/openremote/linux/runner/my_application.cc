// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

#include "my_application.h"
#include "desktop.h"
#include "../environment_log.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  if (auto* active = gtk_application_get_active_window(GTK_APPLICATION(application))) {
    gtk_window_present(active);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  g_signal_connect(window, "window-state-event", G_CALLBACK(+[](
      GtkWidget*, GdkEventWindowState* event, gpointer) -> gboolean {
    or_log::asleep.store((event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0);
    return FALSE;
  }), nullptr);
  gtk_window_set_default_size(window, 1120, 700);
  gtk_widget_set_size_request(GTK_WIDGET(window), 720, 440);
  // A zero-height title widget opts in to GTK client-side resize borders
  // without a second header. The compositor still owns tiling and resizing.
  GtkWidget* spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_window_set_titlebar(window, spacer);
  gtk_widget_set_no_show_all(spacer, TRUE);
  gtk_widget_hide(spacer);
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css,
    "window.openremote {background: transparent;}"
    "window.openremote .titlebar {min-height: 0; padding: 0; margin: 0; border: 0;}"
    "decoration {border-radius: 12px; margin: 8px;"
    " box-shadow: 0 4px 18px 2px rgba(0,0,0,.30), 0 0 0 1px rgba(0,0,0,.15);}"
    "window.maximized decoration, window.fullscreen decoration,"
    "window.tiled decoration {border-radius: 0; margin: 0; box-shadow: none;}", -1, nullptr);
  gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(window)), "openremote");
  gtk_style_context_add_provider_for_screen(gtk_widget_get_screen(GTK_WIDGET(window)),
      GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);

  gtk_window_set_title(window, "OpenRemote");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  const GdkRGBA background_color{0, 0, 0, 0};
  fl_view_set_background_color(view, &background_color);
  g_signal_connect_swapped(view, "size-allocate", G_CALLBACK(gtk_widget_queue_draw), window);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  AttachDesktop(window, view, self->dart_entrypoint_arguments[0] == nullptr ||
                g_strcmp0(self->dart_entrypoint_arguments[0], "--session-window") != 0);
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  if (g_strcmp0(self->dart_entrypoint_arguments[0], "--session-window") == 0)
    g_application_set_flags(application, G_APPLICATION_NON_UNIQUE);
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

// Observe only system state. Neither monitor IDs nor network names are read.
static void observe_environment() {
  auto* display = gdk_display_get_default();
  if (display) {
    g_signal_connect(display, "monitor-added", G_CALLBACK(+[](GdkDisplay*, GdkMonitor*, gpointer) {
      or_log::Observe(or_log::Change::Plug);
    }), nullptr);
    g_signal_connect(display, "monitor-removed", G_CALLBACK(+[](GdkDisplay*, GdkMonitor*, gpointer) {
      or_log::Observe(or_log::Change::Unplug);
    }), nullptr);
    g_signal_connect(gdk_display_get_default_screen(display), "monitors-changed",
                     G_CALLBACK(+[](GdkScreen*, gpointer) {
      auto* monitor = gdk_display_get_primary_monitor(gdk_display_get_default());
      if (!monitor) return;
      GdkRectangle bounds{};
      gdk_monitor_get_geometry(monitor, &bounds);
      or_log::Observe(or_log::Change::Mode, bounds.width, bounds.height, gdk_monitor_get_refresh_rate(monitor));
    }), nullptr);
  }
  g_bus_get(G_BUS_TYPE_SYSTEM, nullptr, [](GObject*, GAsyncResult* result, gpointer) {
    auto* bus = g_bus_get_finish(result, nullptr);
    if (!bus) return;
    g_dbus_connection_signal_subscribe(bus, "org.freedesktop.login1", "org.freedesktop.login1.Manager",
        "PrepareForSleep", "/org/freedesktop/login1", nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
        [](GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar*, GVariant* args, gpointer) {
          if (!g_variant_is_of_type(args, G_VARIANT_TYPE("(b)"))) return;
          gboolean sleeping = FALSE;
          g_variant_get(args, "(b)", &sleeping);
          or_log::Observe(sleeping ? or_log::Change::Sleep : or_log::Change::Wake);
        }, nullptr, nullptr);
    g_dbus_connection_signal_subscribe(bus, "net.hadess.PowerProfiles", "org.freedesktop.DBus.Properties",
        "PropertiesChanged", "/net/hadess/PowerProfiles", "net.hadess.PowerProfiles", G_DBUS_SIGNAL_FLAGS_NONE,
        [](GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar*, GVariant* args, gpointer) {
          if (!g_variant_is_of_type(args, G_VARIANT_TYPE("(sa{sv}as)"))) return;
          g_autoptr(GVariant) changed = g_variant_get_child_value(args, 1);
          const gchar* profile = nullptr;
          if (g_variant_lookup(changed, "ActiveProfile", "&s", &profile))
            or_log::Observe(g_str_equal(profile, "power-saver") ? or_log::Change::Low : or_log::Change::Normal);
        }, nullptr, nullptr);
    g_dbus_connection_signal_subscribe(bus, "org.freedesktop.NetworkManager", "org.freedesktop.DBus.Properties",
        "PropertiesChanged", nullptr, "org.freedesktop.NetworkManager.Device.Wireless", G_DBUS_SIGNAL_FLAGS_NONE,
        [](GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar*, GVariant* args, gpointer) {
          if (!g_variant_is_of_type(args, G_VARIANT_TYPE("(sa{sv}as)"))) return;
          g_autoptr(GVariant) changed = g_variant_get_child_value(args, 1);
          const gchar* ap = nullptr;
          if (g_variant_lookup(changed, "ActiveAccessPoint", "&o", &ap))
            or_log::Observe(g_str_equal(ap, "/") ? or_log::Change::Offline : or_log::Change::Wifi);
        }, nullptr, nullptr);
    // Keep the shared system bus connection while this process receives notifications.
  }, nullptr);
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
  observe_environment();
  or_log::Start([] {
    g_idle_add([](gpointer) -> gboolean {
      or_log::acknowledged.store(or_log::Millis());
      or_log::pending.store(false);
      return G_SOURCE_REMOVE;
    }, nullptr);
  });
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

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, nullptr));
}
