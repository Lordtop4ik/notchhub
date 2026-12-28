#pragma once
#include <windows.h>
#include <functional>
#include <utility>

namespace Platform {
// NotchHub has one primary-screen island. Out-of-context events arrive on
// the thread that installed the hooks, so the callback runs on the UI thread.
class FullscreenWatch final {
public:
    FullscreenWatch(HWND island, std::function<void(bool)> changed)
        : island(island), changed(std::move(changed))
    {
        active = this;
        focus = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                                nullptr, event, 0, 0, WINEVENT_OUTOFCONTEXT);
    }
    FullscreenWatch(const FullscreenWatch &) = delete;
    FullscreenWatch &operator=(const FullscreenWatch &) = delete;
    ~FullscreenWatch()
    {
        active = nullptr;
        if (focus) UnhookWinEvent(focus);
        if (changes) UnhookWinEvent(changes);
    }

    void refresh()
    {
        const auto window = GetForegroundWindow();
        if (window != tracked) {
            if (changes) UnhookWinEvent(changes);
            tracked = window;
            // Some window managers reject a thread-specific hook. Subscribe
            // to the foreground process and filter by HWND in the callback.
            DWORD process = 0;
            if (window) GetWindowThreadProcessId(window, &process);
            // Closing the last foreground window need not activate another.
            changes = process ? SetWinEventHook(EVENT_OBJECT_DESTROY,
                EVENT_OBJECT_LOCATIONCHANGE, nullptr, event, process, 0, WINEVENT_OUTOFCONTEXT) : nullptr;
        }
        changed(coversIsland(window));
    }

private:
    static void CALLBACK event(HWINEVENTHOOK hook, DWORD kind, HWND window, LONG object, LONG child, DWORD, DWORD)
    {
        if (!active) return;
        if (hook == active->focus || (hook == active->changes && window == active->tracked
            && (kind == EVENT_OBJECT_LOCATIONCHANGE || kind == EVENT_OBJECT_HIDE || kind == EVENT_OBJECT_DESTROY)
            && object == OBJID_WINDOW && child == CHILDID_SELF))
            active->refresh();
    }

    bool coversIsland(HWND window) const
    {
        if (!window || window == island || !IsWindowVisible(window) || IsIconic(window)
            || window == GetShellWindow() || window == GetDesktopWindow()) return false;
        wchar_t name[64]{};
        GetClassNameW(window, name, 64);
        if (!lstrcmpW(name, L"WorkerW") || !lstrcmpW(name, L"Progman")) return false;

        // The outer frame of a maximized window can extend past the monitor.
        // Compare its client area instead, excluding the caption and borders.
        MONITORINFO info{};
        info.cbSize = sizeof(info);
        RECT client{};
        POINT origin{};
        if (!GetMonitorInfoW(MonitorFromWindow(island, MONITOR_DEFAULTTOPRIMARY), &info)
            || !GetClientRect(window, &client) || !ClientToScreen(window, &origin)) return false;
        OffsetRect(&client, origin.x, origin.y);
        return EqualRect(&client, &info.rcMonitor);
    }

    static inline FullscreenWatch *active = nullptr;
    HWND island;
    HWND tracked = nullptr;
    HWINEVENTHOOK focus = nullptr, changes = nullptr;
    std::function<void(bool)> changed;
};
}
