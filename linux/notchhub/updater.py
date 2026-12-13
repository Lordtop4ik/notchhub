"""Explicit, verified Debian package updates for the Linux preview channel."""

import hashlib
import json
import re
import tempfile
import time
from pathlib import Path

from PyQt6.QtCore import QCoreApplication, QObject, QProcess, QUrl, pyqtSignal
from PyQt6.QtGui import QGuiApplication
from PyQt6.QtNetwork import QNetworkReply, QNetworkRequest

from .diagnostics import linux_release_version
from .localization import tr

RELEASES = "https://api.github.com/repos/Lordtop4ik/notchhub/releases?per_page=50"
DOWNLOADS = "https://github.com/Lordtop4ik/notchhub/releases/download"
MAX_PACKAGE = 32 * 1024 * 1024


def find_update(releases):
    if not isinstance(releases, list):
        raise ValueError("Invalid release list")
    version = linux_release_version(releases)
    if not version:
        return None
    name = f"notchhub_{version}_all.deb"
    for release in releases:
        if release.get("draft") or release["tag_name"] != f"linux-v{version}":
            continue
        for asset in release["assets"]:
            if asset["name"] != name or asset.get("state") != "uploaded":
                continue
            digest = asset.get("digest") or ""
            if re.fullmatch(r"sha256:[0-9a-f]{64}", digest) and 0 < asset["size"] <= MAX_PACKAGE:
                return version, name, digest[7:], asset["size"]
    raise ValueError("Missing or invalid package metadata")


class Updater(QObject):
    changed = pyqtSignal()

    def __init__(self, store, tray, network):
        super().__init__(tray)
        self.store = store
        self.tray = tray
        self.network = network
        self.message = "Check for the latest Linux preview."
        self.package = None
        self.busy = False
        self.installed = False
        self.automatic_reply = None
        self._replies = set()
        self._cached = None
        self._folder = None
        self._process = QProcess(self)
        self._process.finished.connect(self._finished)
        self._process.errorOccurred.connect(self._process_error)

    @property
    def version(self):
        return self.package[0] if self.package else None

    @property
    def installing(self):
        return self._folder is not None

    def _status(self, message, busy=False):
        self.message = message
        self.busy = busy
        self.changed.emit()

    def _get(self, url, limit, callback):
        request = QNetworkRequest(QUrl(url))
        request.setRawHeader(b"User-Agent", b"NotchHub-Linux")
        request.setTransferTimeout(30000)
        reply = self.network.get(request)
        self._replies.add(reply)

        def finished():
            try:
                ok = reply.error() == QNetworkReply.NetworkError.NoError
                callback(bytes(reply.readAll()) if ok and reply.bytesAvailable() <= limit else None)
            finally:
                self._replies.discard(reply)
                reply.deleteLater()

        def progress(received, total):
            if max(received, total) > limit:
                reply.abort()
            elif url.startswith(DOWNLOADS) and received >= 0:
                self._status(f"Downloading {self.version}… {received * 100 // limit}%", True)

        reply.downloadProgress.connect(progress)
        reply.finished.connect(finished)
        return reply

    def check(self, manual=False):
        settings = self.store.settings
        if self.busy or self.installed:
            return
        if not manual and (not settings.updates or 0 <= time.time() - settings.last_check < 86400):
            return
        self._cached = None
        self.package = None
        self._status("Checking GitHub Releases…", True)

        def checked(data):
            self.automatic_reply = None
            if not manual and not self.store.settings.updates:
                self._status("Daily checks are off.")
                return
            if not data:
                self._status("Could not reach GitHub Releases. Try again later.")
                return
            try:
                self.package = find_update(json.loads(data))
            except (ValueError, KeyError, TypeError, AttributeError):
                self._status("Could not verify the Linux release information.")
                return
            self.store.settings.last_check = time.time()
            self.store.save()
            if self.version:
                self._status(f"Linux preview {self.version} is available.")
                if not manual and self.store.settings.auto_download:
                    self.automatic_reply = self._download(background=True)
                elif not manual:
                    message = (f"Установите {self.version} в настройках обновлений."
                               if self.store.settings.language == "ru" else
                               f"Install {self.version} in Settings → Updates.")
                    self.tray.showMessage("NotchHub", message)
            else:
                self._status("No newer Linux preview is available.")

        reply = self._get(RELEASES, 4 * 1024 * 1024, checked)
        if not manual:
            self.automatic_reply = reply

    def install_or_restart(self):
        if self.busy or not self.package:
            return
        if self.installed:
            # Qt consumes -platform during startup. Keep a working X11 session
            # across updates, including a manual -platform xcb workaround.
            args = ["-platform", "xcb"] if QGuiApplication.platformName() == "xcb" else []
            if QProcess.startDetached("/usr/bin/notchhub", args)[0]:
                QCoreApplication.quit()
            else:
                self._status("Restart failed. Reopen NotchHub from the applications menu.")
            return
        if self._cached is not None:
            self._downloaded(self._cached)
        else:
            self._download(background=False)

    def _download(self, background):
        version, name, _, size = self.package
        self._status(f"Downloading {version}…", True)
        return self._get(f"{DOWNLOADS}/linux-v{version}/{name}", size,
                         lambda data: self._downloaded(data, background))

    def _downloaded(self, data, background=False):
        if background:
            self.automatic_reply = None
            if not (self.store.settings.updates and self.store.settings.auto_download):
                self._status("Automatic download cancelled.")
                return
        _, name, digest, size = self.package
        if not data or len(data) != size or hashlib.sha256(data).hexdigest() != digest:
            self._status("Download failed or checksum mismatch. Nothing was installed.")
            return
        if background:
            self._cached = data
            self._status(f"Linux {self.version} downloaded and verified. Ready to install.")
            self.tray.showMessage("NotchHub", tr(self.message, self.store.settings.language))
            return
        try:
            self._folder = tempfile.TemporaryDirectory(prefix="notchhub-update-")
            path = Path(self._folder.name) / name
            path.write_bytes(data)
        except OSError:
            self._cleanup()
            self._status("Cannot save the update. Check free disk space and try again.")
            return
        self._status("Approve the update in the system dialog. Keep NotchHub open.", True)
        self._process.start("/usr/bin/pkexec", [
            "/usr/bin/apt-get", "--no-remove", "--yes", "install", str(path)
        ])

    def close(self):
        for reply in list(self._replies):
            reply.abort()
        self._replies.clear()
        self.automatic_reply = None

    def _cleanup(self):
        if self._folder:
            self._folder.cleanup()
            self._folder = None

    def _process_error(self, error):
        if error == QProcess.ProcessError.FailedToStart:
            self._cleanup()
            self._status("Cannot start the system installer. Check that pkexec is installed.")

    def _finished(self, code, status):
        self._cleanup()
        if status == QProcess.ExitStatus.NormalExit and code == 0:
            self.installed = True
            self._status(f"Installed {self.version}. Restart NotchHub to finish.")
        elif code in (126, 127):
            self._status("Installation cancelled or not authorized.")
        else:
            self._status("Installation failed. Close other package managers and try again.")
