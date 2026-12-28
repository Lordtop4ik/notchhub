#include "CrashTrace.h"
#include <atomic>
#include <csignal>
#include <cstring>

#ifdef __linux__
#define UNW_LOCAL_ONLY
#include <libunwind.h>
#include <link.h>
#include <fcntl.h>
#include <unistd.h>
#elif defined(_WIN32)
#include <windows.h>
#endif

namespace CrashTrace {
namespace {
// One process-wide recorder. The fatal path uses only preallocated storage,
// lock-free breadcrumbs and the handle opened by the normal application.
std::atomic_flag writing = ATOMIC_FLAG_INIT;
std::atomic<uint8_t> recent[16]{};
static_assert(std::atomic<uint8_t>::is_always_lock_free);
struct Image { uintptr_t start, end; };
Image images[System + 1]{};
Record record;
void frame(uintptr_t ip)
{
    auto &entry = record.frames[record.count++];
    for (unsigned i = App; i <= System; ++i) {
        if (ip >= images[i].start && ip < images[i].end) {
            entry = {i, static_cast<uint32_t>(ip - images[i].start)};
            break;
        }
    }
}
void breadcrumbs()
{
    for (int i = 0; i < 16; ++i) record.events[i] = recent[i].load(std::memory_order_relaxed);
}

#ifdef __linux__
int fd = -1;
constexpr int signalsToCatch[] = {SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE};
struct sigaction previous[5]{};
unsigned installed = 0;

int indexImage(dl_phdr_info *info, size_t, void *)
{
    const char *name = std::strrchr(info->dlpi_name, '/');
    name = name ? name + 1 : info->dlpi_name;
    const char *names[] = {"", "", "libQt6Core.so.6", "libQt6Gui.so.6", "libQt6Quick.so.6",
                           "libQt6Qml.so.6", "libc.so.6", "libstdc++.so.6"};
    for (unsigned i = App; i <= System; ++i) {
        if (std::strcmp(name, names[i])) continue;
        auto &image = images[i];
        image.start = info->dlpi_addr;
        for (int j = 0; j < info->dlpi_phnum; ++j) {
            const auto &p = info->dlpi_phdr[j];
            if (p.p_type == PT_LOAD && (p.p_flags & PF_X))
                image.end = image.start + p.p_vaddr + p.p_memsz;
        }
        break;
    }
    return 0;
}

void fatal(int signal, siginfo_t *, void *context)
{
    if (!writing.test_and_set()) {
        record.code = signal;
        breadcrumbs();
        unw_cursor_t cursor;
        if (unw_init_local2(&cursor, static_cast<unw_context_t *>(context), UNW_INIT_SIGNAL_FRAME) >= 0) {
            do {
                unw_word_t ip = 0;
                if (unw_get_reg(&cursor, UNW_REG_IP, &ip) < 0 || !ip) break;
                frame(ip);
            } while (record.count < 48 && unw_step(&cursor) > 0);
        }
        const auto written = write(fd, &record, sizeof(record));
        (void)written;
    }
    // Never resume the faulting thread, even if a runtime intercepts the signal.
    struct sigaction action{};
    action.sa_handler = SIG_DFL;
    sigemptyset(&action.sa_mask);
    sigaction(signal, &action, nullptr);
    sigset_t unblock;
    sigemptyset(&unblock);
    sigaddset(&unblock, signal);
    sigprocmask(SIG_UNBLOCK, &unblock, nullptr);
    raise(signal);
    _exit(128 + signal);
}
#elif defined(_WIN32)
HANDLE output;
LPTOP_LEVEL_EXCEPTION_FILTER previous;
using Handler = void (*)(int);
Handler previousAbort;

void capture(DWORD code, CONTEXT context)
{
    if (writing.test_and_set()) return;
    record.code = code;
    breadcrumbs();
    while (context.Rip && record.count < 48) {
        frame(context.Rip);
        DWORD64 base = 0;
        auto *function = RtlLookupFunctionEntry(context.Rip, &base, nullptr);
        if (!function) {
            if (!ReadProcessMemory(GetCurrentProcess(), reinterpret_cast<void *>(context.Rsp),
                                   &context.Rip, sizeof(context.Rip), nullptr)) break;
            context.Rsp += sizeof(DWORD64);
        } else {
            void *data = nullptr;
            DWORD64 establisher = 0;
            RtlVirtualUnwind(UNW_FLAG_NHANDLER, base, context.Rip, function, &context,
                             &data, &establisher, nullptr);
        }
    }
    DWORD written = 0;
    WriteFile(output, &record, sizeof(record), &written, nullptr);
}
LONG WINAPI fatal(EXCEPTION_POINTERS *error)
{
    capture(error->ExceptionRecord->ExceptionCode, *error->ContextRecord);
    return previous ? previous(error) : EXCEPTION_CONTINUE_SEARCH;
}
void aborted(int)
{
    CONTEXT context{};
    RtlCaptureContext(&context);
    capture(SIGABRT, context);
    if (previousAbort != SIG_DFL && previousAbort != SIG_IGN) previousAbort(SIGABRT);
    TerminateProcess(GetCurrentProcess(), SIGABRT);
}
#endif
}

void remember(uint8_t event)
{
    for (int i = 0; i < 15; ++i) recent[i].store(recent[i+1].load(std::memory_order_relaxed),
                                                std::memory_order_relaxed);
    recent[15].store(event, std::memory_order_relaxed);
}

bool start(const std::filesystem::path &path)
{
    record = {};
    writing.clear();
    for (auto &value : recent) value.store(0);
#ifdef __linux__
    fd = open(path.c_str(), O_WRONLY | O_CLOEXEC | O_CREAT | O_EXCL, 0600);
    if (fd < 0) return false;
    dl_iterate_phdr(indexImage, nullptr);
    struct sigaction action{};
    action.sa_sigaction = fatal;
    action.sa_flags = SA_SIGINFO | SA_RESETHAND | SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    for (int signal : signalsToCatch) {
        if (sigaction(signal, &action, &previous[installed]) != 0) {
            stop();
            unlink(path.c_str());
            return false;
        }
        ++installed;
    }
    return true;
#elif defined(_WIN32)
    // Qt and the application can use different CRT descriptor tables.
    output = CreateFileW(path.c_str(), GENERIC_WRITE, FILE_SHARE_READ, nullptr, CREATE_NEW,
                         FILE_ATTRIBUTE_NORMAL, nullptr);
    if (output == INVALID_HANDLE_VALUE) return false;
    const wchar_t *names[] = {nullptr, nullptr, L"Qt6Core.dll", L"Qt6Gui.dll", L"Qt6Quick.dll",
                              L"Qt6Qml.dll", L"ucrtbase.dll", L"ntdll.dll"};
    for (unsigned i = App; i <= System; ++i) {
        const auto base = reinterpret_cast<uintptr_t>(GetModuleHandleW(names[i]));
        if (!base) continue;
        auto *dos = reinterpret_cast<const IMAGE_DOS_HEADER *>(base);
        auto *nt = reinterpret_cast<const IMAGE_NT_HEADERS *>(base + dos->e_lfanew);
        images[i] = {base, base + nt->OptionalHeader.SizeOfImage};
    }
    previousAbort = std::signal(SIGABRT, aborted);
    if (previousAbort == SIG_ERR) {
        CloseHandle(output);
        DeleteFileW(path.c_str());
        return false;
    }
    previous = SetUnhandledExceptionFilter(fatal);
    return true;
#else
    return false;
#endif
}

void stop()
{
#ifdef __linux__
    while (installed) {
        --installed;
        sigaction(signalsToCatch[installed], &previous[installed], nullptr);
    }
    close(fd);
#elif defined(_WIN32)
    SetUnhandledExceptionFilter(previous);
    std::signal(SIGABRT, previousAbort);
    CloseHandle(output);
#endif
}
}
