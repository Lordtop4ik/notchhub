import GLib from 'gi://GLib';
import { Extension } from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

export default class NotchHubAnchorExtension extends Extension {
    enable() {
        this._tracked = new Map();
        this._timeouts = new Set();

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

    disable() {
        if (this._createdId) {
            global.display.disconnect(this._createdId);
            this._createdId = null;
        }
        for (const id of this._timeouts) {
            GLib.Source.remove(id);
        }
        this._timeouts.clear();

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
    }

    _isNotchHub(win) {
        if (!win) return false;
        const title = (win.get_title() || '').toLowerCase();
        const wmClass = (win.get_wm_class() || '').toLowerCase();
        const wmInst = (win.get_wm_class_instance() || '').toLowerCase();
        return (
            title === 'notchhub' ||
            wmClass.includes('notchhub') ||
            wmInst.includes('notchhub')
        );
    }

    _maybeTrack(win) {
        if (!win || this._tracked.has(win)) return;

        // Sometimes title/wm_class is populated a tick after window-created on Wayland
        if (!this._isNotchHub(win)) {
            const titleId = win.connect('notify::title', () => {
                if (this._isNotchHub(win)) {
                    try { win.disconnect(titleId); } catch (_e) {}
                    this._attach(win);
                }
            });
            const unmanId = win.connect('unmanaged', () => {
                try { win.disconnect(titleId); } catch (_e) {}
                try { win.disconnect(unmanId); } catch (_e) {}
            });
            return;
        }
        this._attach(win);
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
            })
        );
        this._tracked.set(win, sigIds);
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
        if (!win) return;
        const mon = Main.layoutManager.primaryMonitor;
        if (!mon) return;

        try {
            if (!win.is_above()) {
                win.make_above();
            }
            if (!win.is_on_all_workspaces()) {
                win.stick();
            }
            const rect = win.get_frame_rect();
            if (rect.width <= 0 || rect.height <= 0) return;

            const panelH = Main.panel && Main.panel.visible ? Math.round(Main.panel.height) : 0;
            const targetX = mon.x + Math.round((mon.width - rect.width) / 2);
            const targetY = mon.y + panelH;

            if (Math.abs(rect.x - targetX) > 2 || Math.abs(rect.y - targetY) > 2) {
                win.move_frame(false, targetX, targetY);
            }
        } catch (_e) {
            // Ignore transient Mutter state errors during close/resize
        }
    }
}
