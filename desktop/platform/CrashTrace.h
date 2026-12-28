#pragma once
#include <cstdint>
#include <filesystem>

namespace CrashTrace {
// Stable on-disk layout. No strings, registers, absolute pointers or memory dumps.
enum Module : uint32_t { Unknown, App, Core, Gui, Quick, Qml, Runtime, System };
struct Frame { uint32_t module, offset; };
struct Record {
    uint32_t magic = 0x4e480001;
    uint32_t code = 0;
    uint32_t count = 0;
    Frame frames[48]{};
    uint8_t events[16]{};
};
static_assert(sizeof(Record) == 412);
bool start(const std::filesystem::path &path);
void remember(uint8_t event);
void stop();
}
