"""Bundle a Release build in a clean Ubuntu 24.04 amd64 build environment."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1]
QT = Path('/usr/lib/x86_64-linux-gnu/qt6')
SYSTEM = re.compile(r'lib(c|m|pthread|resolv|dl|util|rt|gcc_s|stdc\+\+|GL|drm|gbm|vulkan)\.so\.')


def libraries(files):
    output = subprocess.check_output(['ldd', *map(str, files)], text=True)
    if 'not found' in output:
        raise RuntimeError('\n'.join(line for line in output.splitlines() if 'not found' in line))
    return {name: Path(path) for name, path in re.findall(r'\s+(\S+) => (/\S+) ', output)
            if not SYSTEM.match(name)}


def stage(build, root):
    usr = root / 'usr'
    binary = usr / 'bin/notchhub-desktop'
    binary.parent.mkdir(parents=True)
    shutil.copy2(build / binary.name, binary)
    subprocess.run(['strip', str(binary)], check=True)
    shutil.copy2(HERE / 'AppRun', root)
    shutil.copy2(HERE.parent / 'local.notchhub.NotchHub.desktop', root)
    shutil.copy2(PROJECT.parent / 'Resources/AppIcon.png', root / 'local.notchhub.NotchHub.png')
    shutil.copytree(HERE.parent / 'gnome', usr / 'share/notchhub/gnome')
    (binary.parent / 'qt.conf').write_text('[Paths]\nPrefix=..\nPlugins=plugins\nQmlImports=qml\n')
    for module in ('QtQuick', 'QtQml', 'QtMultimedia'):
        shutil.copytree(QT / 'qml' / module, usr / 'qml' / module)
    for plugin in ('imageformats', 'iconengines', 'tls', 'wayland-decoration-client',
                   'wayland-graphics-integration-client', 'wayland-shell-integration',
                   'xcbglintegrations', 'egldeviceintegrations'):
        shutil.copytree(QT / 'plugins' / plugin, usr / 'plugins' / plugin)
    for plugin in ('platforms/libqxcb', 'platforms/libqwayland-egl', 'platforms/libqwayland-generic',
                   'platforms/libqoffscreen', 'multimedia/libffmpegmediaplugin'):
        dest = usr / 'plugins' / (plugin + '.so')
        dest.parent.mkdir(exist_ok=True)
        shutil.copy2(QT / 'plugins' / dest.relative_to(usr / 'plugins'), dest)

    libs = usr / 'lib'
    libs.mkdir()
    files = [binary, *usr.rglob('*.so')]
    for soname, source in libraries(files).items():
        target = libs / soname
        shutil.copy2(source, target)
        # Distribution RUNPATHs override the inherited AppDir search path.
        if soname in ('libproxy.so.1', 'libpulse.so.0', 'libpxbackend-1.0.so'):
            subprocess.run(['patchelf', '--remove-rpath', str(target)], check=True)
    # Use a private search path without exporting LD_LIBRARY_PATH to desktop tools.
    for obj in files:
        rpath = '$ORIGIN/' + os.path.relpath(libs, obj.parent)
        subprocess.run(['patchelf', '--force-rpath', '--set-rpath', rpath, str(obj)], check=True)
    shutil.copy2(HERE / 'fonts.conf', usr / 'share/notchhub/fonts.conf')
    docs = usr / 'share/doc'
    for license_file in Path('/usr/share/doc').glob('*/copyright'):
        dest = docs / license_file.relative_to('/usr/share/doc')
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(license_file, dest)
    shutil.copytree('/usr/share/common-licenses', usr / 'share/common-licenses')
    shutil.copytree(PROJECT, usr / 'src/desktop')
    (usr / 'src/Resources').mkdir()
    shutil.copy2(PROJECT.parent / 'Resources/AppIcon.png', usr / 'src/Resources/AppIcon.png')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('build', 'tool', 'runtime', 'out'):
        parser.add_argument('--' + name, required=True, type=Path)
    args = parser.parse_args()
    version = (args.build / 'notch-version.txt').read_text().strip()
    if not re.fullmatch(r'\d+\.\d+\.\d+(-preview\d+)?', version):
        raise ValueError('Invalid version')
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        root = Path(work) / 'NotchHub.AppDir'
        stage(args.build, root)
        dest = args.out / f'NotchHub-Desktop-{version}-x86_64.AppImage'
        subprocess.run([str(args.tool), '--runtime-file', str(args.runtime), str(root), str(dest)],
                       check=True, env=dict(os.environ, ARCH='x86_64', VERSION=version))


if __name__ == '__main__':
    main()
