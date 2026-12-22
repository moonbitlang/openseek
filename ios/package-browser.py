"""Package the shared browser release as a WKWebView document and its subresources."""

import mimetypes
import os
from pathlib import Path
import plistlib
import subprocess
import sys
from urllib.parse import quote

root = Path(__file__).resolve().parent.parent


def bundle_version():
    with (root / "ios/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    marketing = os.environ.get("MARKETING_VERSION") or info["CFBundleShortVersionString"]
    build = os.environ.get("CURRENT_PROJECT_VERSION") or info["CFBundleVersion"]
    return f"{marketing} ({build})"


def host_build_env():
    """Return a host macOS environment stripped of Xcode's iOS cross-build settings."""
    env = {}
    for key in (
        "HOME",
        "USER",
        "LOGNAME",
        "SHELL",
        "TMPDIR",
        "LANG",
        "DEVELOPER_DIR",
        "MOON_HOME",
        "SEEKMOON_BROWSER_RELEASE",
        "HTTP_PROXY",
        "HTTPS_PROXY",
        "ALL_PROXY",
        "NO_PROXY",
        "http_proxy",
        "https_proxy",
        "all_proxy",
        "no_proxy",
        "SSL_CERT_FILE",
        "NODE_EXTRA_CA_CERTS",
    ):
        if key in os.environ:
            env[key] = os.environ[key]
    for key, value in os.environ.items():
        if key.startswith("LC_"):
            env[key] = value
    # Strip Xcode's internal toolchain bin dirs so host native build scripts
    # invoked by `moon` resolve `/usr/bin/cc` (which selects the macOS SDK)
    # instead of calling the raw toolchain `cc` without an SDKROOT.
    raw_entries = os.environ.get("PATH", "").split(os.pathsep)
    clean_entries = [
        entry
        for entry in raw_entries
        if entry and ".xctoolchain/" not in entry and "/Contents/Developer/" not in entry
    ]
    env["PATH"] = os.pathsep.join(clean_entries)
    env.setdefault("SEEKMOON_BROWSER_RELEASE", bundle_version())
    return env


prebuilt = os.environ.get("SEEKMOON_BROWSER_DIR")
if prebuilt:
    browser = Path(prebuilt)
    if not (browser / "index.html").is_file():
        raise FileNotFoundError(f"SEEKMOON_BROWSER_DIR does not contain index.html: {browser}")
else:
    # Xcode gives each target, platform and configuration its own intermediates.
    staging = Path(os.environ["TARGET_TEMP_DIR"]) / "seekmoon-browser"
    browser = staging / "browser"
    subprocess.run(
        ["node", "desktop/package/build.mjs", "browser", "--release", "--staging-dir", str(staging)],
        cwd=root, check=True, env=host_build_env(),
    )


def resource(path, url):
    mime = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
    if path.suffix in (".js", ".mjs"):
        mime = "text/javascript"
    data = path.read_bytes()
    if path == browser / "index.html":
        # Let the host restore the account before the frontend reads its store.
        entry = b'<script type="module" src="/assets/frontend.js"></script>'
        if data.count(entry) != 1:
            raise ValueError("Cannot identify the packaged console entry module")
        data = data.replace(entry, b'<link id="seekmoon-entry" rel="modulepreload" href="/assets/frontend.js">')
    return {
        "WebResourceURL": url,
        "WebResourceMIMEType": mime,
        "WebResourceData": data,
    }


# An empty main-resource URL lets WKWebView use the requested /cloud or
# /device/... route as the document URL, including on a cold launch.
origin = "https://moonbit365.com/"
files = [
    path
    for path in [browser / "sw.js", *sorted((browser / "assets").rglob("*"))]
    if path.is_file() and path.suffix not in (".br", ".gz")
]
archive = {
    "WebMainResource": resource(browser / "index.html", ""),
    "WebSubresources": [
        resource(path, origin + quote(path.relative_to(browser).as_posix()))
        for path in files
    ],
}
output = Path(sys.argv[1])
output.parent.mkdir(parents=True, exist_ok=True)
temporary = output.with_suffix(".tmp")
# Keep the offline bundle compressed after installation.
subprocess.run(
    ["/usr/bin/compression_tool", "-encode", "-a", "lzfse", "-o", str(temporary)],
    input=plistlib.dumps(archive, fmt=plistlib.FMT_BINARY),
    check=True,
)
os.replace(temporary, output)
