#pragma once
class QDrag;
class QWindow;
namespace Platform {
void dragFiles(QDrag *drag);
void selectBackend(int argc, char **argv);
void prepare(QWindow *window);
void allowKeyboard(QWindow *window);
void fullscreenPolicy(QWindow *window, bool hide);
void place(QWindow *window, int offset, bool hideInFullscreen);
}
