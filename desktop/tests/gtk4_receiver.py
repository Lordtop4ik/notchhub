"""Receive a real Xdnd transfer through GTK's separate selection window."""
import os
import subprocess
import sys

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, GLib, Gtk

if "/xvfb-run." not in os.environ.get("XAUTHORITY", ""):
    sys.exit(2)

loop = GLib.MainLoop()
received = []


def drop(target, files, x, y):
    received.extend(file.get_path() for file in files.get_files())
    loop.quit()
    return True


window = Gtk.Window(title="NotchHub GTK receiver")
window.set_default_size(340, 280)
target = Gtk.DropTarget.new(Gdk.FileList, Gdk.DragAction.COPY)
target.set_preload(os.environ.get("NOTCH_TEST_PRELOAD") == "1")
target.connect("drop", drop)
window.add_controller(target)
window.present()
subprocess.run(["xdotool", "search", "--onlyvisible", "--sync", "--name",
                "^NotchHub GTK receiver$", "windowmove", "%1", "350", "150"],
               check=True, timeout=3)
print("ready", flush=True)
loop.run()
sys.exit(0 if received == sys.argv[1:] else 1)
