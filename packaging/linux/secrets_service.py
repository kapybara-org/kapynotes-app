#!/usr/bin/env python3
"""A keyring that refuses, on smoke_test.sh's private session bus.

    secrets_service.py

Owns org.freedesktop.secrets and answers every call with AccessDenied, as a
keyring does when a sandbox's policy refuses the caller or the wallet behind
it is broken. Prints "ready" once the name is owned. The app must start
anyway and say that sign-in isn't kept after quit.
"""

import sys

from gi.repository import Gio, GLib

NODE = Gio.DBusNodeInfo.new_for_xml(
    """
<node>
  <interface name="org.freedesktop.Secret.Service">
    <method name="OpenSession">
      <arg type="s" direction="in"/>
      <arg type="v" direction="in"/>
      <arg type="v" direction="out"/>
      <arg type="o" direction="out"/>
    </method>
    <method name="ReadAlias">
      <arg type="s" direction="in"/>
      <arg type="o" direction="out"/>
    </method>
    <method name="SearchItems">
      <arg type="a{ss}" direction="in"/>
      <arg type="ao" direction="out"/>
      <arg type="ao" direction="out"/>
    </method>
  </interface>
  <interface name="org.freedesktop.DBus.Properties">
    <method name="GetAll">
      <arg type="s" direction="in"/>
      <arg type="a{sv}" direction="out"/>
    </method>
  </interface>
</node>
"""
)


def refuse(connection, sender, path, interface, method, parameters, invocation):
    invocation.return_dbus_error(
        "org.freedesktop.DBus.Error.AccessDenied", f"{method} refused by the smoke test"
    )


def acquired(connection, name):
    for interface in NODE.interfaces:
        connection.register_object("/org/freedesktop/secrets", interface, refuse, None, None)
    print("ready", flush=True)


def lost(connection, name):
    sys.exit(f"could not own {name}")


Gio.bus_own_name(
    Gio.BusType.SESSION, "org.freedesktop.secrets", Gio.BusNameOwnerFlags.NONE, None, acquired, lost
)
GLib.MainLoop().run()
