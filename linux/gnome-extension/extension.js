import GLib from 'gi://GLib';
import { Extension } from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

export default class NotchHubAnchorExtension extends Extension {
    enable() {
        this._tracked = new Map();
        this._timeouts = new Set();
        this._pending = new Map();
        this._dateMenuHidden = false;
        this._dateMenuPrevVisible = true;

        this._colorPath = GLib.build_filenamev([GLib.get_user_runtime_dir(), 'notchhub-panel-color']);
        this._styleId = Main.panel.connect('style-changed', () => this._syncColor());
        this._syncColor();

        const refresh = () => {
            for (const win of this._tracked.keys())
                this._scheduleAnchor(win);
        };
        this._fullscreenId = global.display.connect('in-fullscreen-changed', refresh);
        this._focusId = global.display.connect('notify::focus-window', refresh);

        this._createdId = global.display.connect('window-created', (_display, win) => {
            this._maybeTrack(win);
        });

        for (const actor of global.get_window_actors()) {
            const win = actor.meta_window;
            if (win) {
                this._maybeTrack(win);
            }
        }
    }

    _syncColor() {
        try {
            const color = Main.panel.get_theme_node().get_background_color();
            // The notch uses white foregrounds. Keep the dark fallback on light or clear panels.
            if (!color.alpha || Math.max(color.red, color.green, color.blue) > 110) {
                GLib.unlink(this._colorPath);
                return;
            }
            const rgb = [color.red, color.green, color.blue]
                .map(c => c.toString(16).padStart(2, '0')).join('');
            GLib.file_set_contents(this._colorPath, rgb);
        } catch (_e) {
            // The panel may not have a theme node yet during shell startup.
        }
    }

    disable() {
        global.display.disconnect(this._fullscreenId);
        global.display.disconnect(this._focusId);
        Main.panel.disconnect(this._styleId);
        GLib.unlink(this._colorPath);
        if (this._createdId) {
            global.display.disconnect(this._createdId);
            this._createdId = null;
        }
        for (const id of this._timeouts) {
            GLib.Source.remove(id);
        }
        this._timeouts.clear();

        for (const win of this._pending.keys())
            this._stopWaiting(win);
        for (const [win, sigIds] of this._tracked.entries()) {
            for (const sid of sigIds) {
                try {
                    win.disconnect(sid);
                } catch (_e) {
                    // Window may already be destroyed
                }
            }
        }
        this._tracked.clear();
        this._setDateMenuHidden(false);
    }

    _setDateMenuHidden(hidden) {
        const dateMenu = Main.panel && Main.panel.statusArea
            ? Main.panel.statusArea.dateMenu
            : null;
        const container = dateMenu ? dateMenu.container : null;
        if (!container) return;

        if (hidden && !this._dateMenuHidden) {
            this._dateMenuPrevVisible = container.visible;
            container.visible = false;
            this._dateMenuHidden = true;
        } else if (!hidden && this._dateMenuHidden) {
            container.visible = this._dateMenuPrevVisible;
            this._dateMenuHidden = false;
        }
    }

    _isNotchHub(win) {
        if (!win) return false;
        const title = (win.get_title() || '').toLowerCase();
        return title === 'notchhub';
    }

    _maybeTrack(win) {
        if (!win || this._tracked.has(win)) return;

        // A Wayland window can acquire its title after window-created.
        if (this._isNotchHub(win)) {
            this._attach(win);
        } else if (!this._pending.has(win)) {
            this._pending.set(win, [
                win.connect('notify::title', () => {
                    if (this._isNotchHub(win)) {
                        this._stopWaiting(win);
                        this._attach(win);
                    }
                }),
                win.connect('unmanaged', () => this._stopWaiting(win)),
            ]);
        }
    }

    _stopWaiting(win) {
        for (const id of this._pending.get(win) || [])
            win.disconnect(id);
        this._pending.delete(win);
    }

    _attach(win) {
        if (!win || this._tracked.has(win)) return;

        const sigIds = [];
        sigIds.push(win.connect('size-changed', () => this._scheduleAnchor(win)));
        sigIds.push(win.connect('shown', () => this._scheduleAnchor(win)));
        sigIds.push(
            win.connect('unmanaged', () => {
                const ids = this._tracked.get(win) || [];
                for (const sid of ids) {
                    try { win.disconnect(sid); } catch (_e) {}
                }
                this._tracked.delete(win);
                if (this._tracked.size === 0) {
                    this._setDateMenuHidden(false);
                }
            })
        );
        this._tracked.set(win, sigIds);
        this._setDateMenuHidden(true);
        this._scheduleAnchor(win);
    }

    _scheduleAnchor(win) {
        const id = GLib.idle_add(GLib.PRIORITY_DEFAULT_IDLE, () => {
            this._timeouts.delete(id);
            this._anchor(win);
            return GLib.SOURCE_REMOVE;
        });
        this._timeouts.add(id);
    }

    _anchor(win) {
        if (!this._tracked.has(win)) return;
        const mon = Main.layoutManager.primaryMonitor;
        if (!mon) return;

        try {
            const focus = global.display.focus_window;
            const covered = focus && focus !== win && focus.get_monitor() === mon.index &&
                focus.is_fullscreen();
            if (covered || global.display.get_monitor_in_fullscreen(mon.index)) {
                if (win.is_above())
                    win.unmake_above();
                win.lower();
                return;
            }
            if (!win.is_above()) {
                win.make_above();
            }
            if (!win.is_on_all_workspaces()) {
                win.stick();
            }
            this._setDateMenuHidden(true);
            const rect = win.get_frame_rect();
            if (rect.width <= 0 || rect.height <= 0) return;

            const targetX = mon.x + Math.round((mon.width - rect.width) / 2);
            const targetY = mon.y;

            if (Math.abs(rect.x - targetX) > 2 || Math.abs(rect.y - targetY) > 2) {
                win.move_frame(false, targetX, targetY);
            }
        } catch (_e) {
            // Ignore transient Mutter state errors during close/resize
        }
    }
}
