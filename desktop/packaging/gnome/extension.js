import GLib from 'gi://GLib';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

function offsetFor(win) {
    if (!['local.notchhub.NotchHub', 'notchhub-desktop'].includes(win.get_wm_class()))
        return null;
    const match = /^NotchHub Desktop \[(\d{1,3})\]/.exec(win.get_title() ?? '');
    return match ? Math.min(Number(match[1]), 100) : null;
}

// Wayland clients cannot place themselves. Only the island is anchored,
// leaving the preferences dialog, previews and the legacy client untouched.
export default class NotchHubDesktop extends Extension {
    enable() {
        this._windows = new Map();
        this._pending = 0;
        this._signals = [
            [global.display, 'window-created', (_display, win) => this._watch(win)],
            [global.display, 'in-fullscreen-changed', () => this._schedule()],
            [global.display, 'workareas-changed', () => this._schedule()],
            [Main.layoutManager, 'monitors-changed', () => this._schedule()],
        ].map(([object, name, callback]) => [object, object.connect(name, callback)]);
        for (const actor of global.get_window_actors())
            this._watch(actor.meta_window, true);
    }

    _watch(win, existing = false) {
        if (!win || this._windows.has(win) || (existing && offsetFor(win) === null))
            return;
        // A new Wayland toplevel can have neither title nor app ID yet.
        // Mutter assigns focus just before 'shown'. Only restore the previous
        // app on the first map of the island, never on a click or in settings.
        let previous = existing ? null : global.display.focus_window;
        const signals = [
            win.connect('unmanaged', () => this._forget(win)),
            win.connect('notify::title', () => {
                if (offsetFor(win) !== null)
                    this._schedule();
            }),
            win.connect('shown', () => {
                if (offsetFor(win) === null) {
                    this._forget(win);
                    return;
                }
                if (previous && previous !== win && global.display.focus_window === win &&
                    previous.get_compositor_private() && previous.showing_on_its_workspace())
                    previous.activate(global.get_current_time());
                previous = null;
                this._schedule();
            }),
        ];
        this._windows.set(win, signals);
        if (offsetFor(win) !== null)
            this._schedule();
    }

    _forget(win) {
        for (const id of this._windows.get(win) ?? [])
            win.disconnect(id);
        this._windows.delete(win);
    }

    _schedule() {
        if (this._pending)
            return;
        this._pending = GLib.idle_add(GLib.PRIORITY_DEFAULT_IDLE, () => {
            this._pending = 0;
            const mon = Main.layoutManager.primaryMonitor;
            if (!mon)
                return GLib.SOURCE_REMOVE;
            for (const [win, signals] of this._windows) {
                const offset = offsetFor(win);
                if (offset === null)
                    continue;
                if (signals.length === 3)
                    signals.push(win.connect('size-changed', () => this._schedule()));
                if (!win.get_title().endsWith(' [always]') &&
                    global.display.get_monitor_in_fullscreen(mon.index)) {
                    win.unmake_above();
                    win.lower();
                    continue;
                }
                if (!win.is_above())
                    win.make_above();
                if (!win.is_on_all_workspaces())
                    win.stick();
                const frame = win.get_frame_rect();
                const panel = Main.panel.visible ? Math.round(Main.panel.height) : 0;
                const x = mon.x + Math.round((mon.width - frame.width) / 2);
                const y = mon.y + panel + offset;
                if (frame.width > 0 && (frame.x !== x || frame.y !== y))
                    win.move_frame(false, x, y);
            }
            return GLib.SOURCE_REMOVE;
        });
    }

    disable() {
        if (this._pending)
            GLib.Source.remove(this._pending);
        for (const [object, id] of this._signals)
            object.disconnect(id);
        for (const win of this._windows.keys())
            this._forget(win);
    }
}
