# Licences

[← Back to the README](../README.md)

This repository's scripts and patches, like Wine itself, are licensed under the GNU Lesser General Public License, version 2.1 or later: see `COPYING.LIB`. The engine archive is Wine under that licence, plus the third-party software listed above under its own licences.

## Third-party software in the archive

Besides Wine and Wine Staging, the archive bundles the libraries below. Each one's licence files, taken from its source, are in the archive under `Contents/Resources/wine/share/doc/third-party/`; that folder's `README.txt` lists the exact versions in each release. MacPorts libraries come from the MacPorts ports tree of the build, with MacPorts and the overlay pinned in `build/pins.env`. Their sources are the ports' distfiles, from the projects' sites or distfiles.macports.org.

| Library | Licence | Source |
|---|---|---|
| FreeType | FreeType licence or GPL-2 | MacPorts `freetype` |
| GnuTLS, with nettle, GMP, libtasn1, libidn2, libunistring, p11-kit | LGPL-2.1+ (GnuTLS, nettle, libtasn1, libidn2), LGPL-3+ (GMP, libunistring), p11-kit's permissive licence | MacPorts `gnutls`, `nettle`, `gmp`, `libtasn1`, `libidn2`, `libunistring`, `p11-kit` |
| libintl, libiconv | LGPL | MacPorts `gettext-runtime`, `libiconv` |
| zlib, bzip2, libpng, Brotli, Zstandard, libffi | zlib, BSD, zlib, MIT, BSD, MIT | MacPorts `zlib`, `bzip2`, `libpng`, `brotli`, `zstd`, `libffi` |
| SDL2 | zlib | MacPorts `libsdl2` |
| Vulkan loader | Apache-2.0 | MacPorts `vulkan-loader` |
| MoltenVK | Apache-2.0 | MacPorts `MoltenVK-latest` (Khronos' release build) |
| libpcap | BSD | MacPorts `libpcap` |
| libinotify-kqueue | MIT | Gcenx's overlay `libinotify` |
| GStreamer.framework (GStreamer, GLib, FFmpeg's libav*, plugins) | LGPL-2.1+ for GStreamer; the bundled plugins and libraries keep their own licences (LGPL, MIT, BSD, GPL for some plugins) | [Sikarugir-App/gstreamer](https://github.com/Sikarugir-App/gstreamer) at the framework's version tag, via Gcenx's overlay `gstreamer.framework` |
| Wine Mono | Mixed by component (MIT, LGPL, GPL with exceptions, MS-PL, zlib) | [dl.winehq.org/wine/wine-mono](https://dl.winehq.org/wine/wine-mono/) |
| Wine Gecko | MPL-2.0 and others | [dl.winehq.org/wine/wine-gecko](https://dl.winehq.org/wine/wine-gecko/) |
