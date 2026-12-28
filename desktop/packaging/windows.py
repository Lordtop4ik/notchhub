"""Stage the Qt 6.8 MinGW release and build a per-user x64 NSIS installer."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


QML_MODULES = (
    "QtQml", "QtQml/Models", "QtQml/WorkerScript", "QtMultimedia",
    "QtQuick", "QtQuick/Window", "QtQuick/Controls", "QtQuick/Controls/impl",
    "QtQuick/Controls/Basic", "QtQuick/Controls/Basic/impl", "QtQuick/Layouts",
    "QtQuick/Shapes", "QtQuick/Templates",
)
PLUGINS = (
    "platforms/qwindows.dll", "tls/qschannelbackend.dll", "iconengines/qsvgicon.dll",
    "networkinformation/qnetworklistmanager.dll", "multimedia/windowsmediaplugin.dll",
    "imageformats/qgif.dll", "imageformats/qico.dll", "imageformats/qjpeg.dll",
    "imageformats/qsvg.dll",
)
RUNTIMES = ("libgcc_s_seh-1.dll", "libstdc++-6.dll", "libwinpthread-1.dll")


def stage(args, root):
    dest = root / "app"
    dest.mkdir()
    binaries = []

    def copy(source, relative):
        target = dest / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        if target.suffix.lower() in (".exe", ".dll"):
            binaries.append(target)

    copy(args.build / "notchhub-desktop.exe", "notchhub-desktop.exe")
    for plugin in PLUGINS:
        copy(args.qt / "plugins" / plugin, Path("plugins") / plugin)
    for module in QML_MODULES:
        folder = Path("qml") / module
        copy(args.qt / folder / "qmldir", folder / "qmldir")
        for source in sorted((args.qt / folder).iterdir()):
            if source.suffix.lower() in (".qml", ".dll", ".js"):
                copy(source, folder / source.name)

    for name in RUNTIMES:
        library = next((p / name for p in (args.runtime, args.qt / "bin", args.qt)
                        if (p / name).is_file()), None)
        if not library:
            raise FileNotFoundError(name)
        copy(library, name)

    # Follow the PE import table, including QML plugins loaded only at runtime.
    qt_libs = {p.name.lower(): p for p in (args.qt / "bin").glob("Qt6*.dll")}
    while binaries:
        binary = binaries.pop()
        table = subprocess.check_output([args.objdump, "-p", binary], text=True, errors="replace")
        for name in re.findall(r"DLL Name:\s+(Qt6[\w-]+\.dll)", table, re.IGNORECASE):
            dependency = qt_libs[name.lower()]
            if not (dest / dependency.name).exists():
                copy(dependency, dependency.name)
    (dest / "qt.conf").write_text("[Paths]\nPrefix=.\nPlugins=plugins\nQmlImports=qml\n")
    for filename in ("GPL-3", "LGPL-3"):
        copy(args.licenses / filename, Path("licenses") / (filename + ".txt"))
    copy(Path(__file__).with_name("NOTICES.txt"), "licenses/NOTICES.txt")

    # Remove only files shipped in the installer. Preserve user-created files,
    # including unexpected files under the installation directory.
    commands = []
    for path in sorted(dest.rglob("*"), reverse=True):
        relative = str(path.relative_to(dest)).replace("/", "\\")
        if any(c in relative for c in '"$\r\n'):
            raise ValueError(relative)
        action = "RMDir" if path.is_dir() else "Delete"
        commands.append(f'{action} "$INSTDIR\\{relative}"')
    (root / "uninstall.nsh").write_text("\n".join(commands) + "\n", encoding="utf-8")
    version = (args.build / "notch-version.txt").read_text().strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+(-preview\d+)?", version):
        raise ValueError("Invalid application version")
    (root / "version.nsh").write_text(f'!define VERSION "{version}"\n')
    for name in ("notchhub.ico", "installer.nsi"):
        shutil.copyfile(Path(__file__).with_name(name), root / name)
    return f"NotchHub-Desktop-{version}-x64.exe"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", required=True, type=Path)
    parser.add_argument("--qt", required=True, type=Path)
    parser.add_argument("--runtime", required=True, type=Path, help="MinGW bin directory")
    parser.add_argument("--licenses", required=True, type=Path, help="Directory with GPL-3 and LGPL-3")
    parser.add_argument("--objdump", default="objdump")
    parser.add_argument("--makensis", default="makensis")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--stage-only", action="store_true", help="Create a new staging folder for cross builds")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    if args.stage_only:
        folder = Path(tempfile.mkdtemp(prefix="nsis-", dir=args.out))
        stage(args, folder)
        print(folder.resolve())
        return
    with tempfile.TemporaryDirectory() as tmp:
        name = stage(args, Path(tmp))
        subprocess.run([args.makensis, "-V2", "installer.nsi"], cwd=tmp, check=True)
        shutil.copyfile(Path(tmp) / name, args.out / name)
        print(args.out / name)


if __name__ == "__main__":
    main()
