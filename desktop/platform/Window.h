#pragma once
class QWindow;
namespace Platform {
void selectBackend(int argc, char **argv);
void prepare(QWindow *window);
void allowKeyboard(QWindow *window);
void place(QWindow *window, int offset);
}
