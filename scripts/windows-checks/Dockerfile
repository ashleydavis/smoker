#
# Wine and Git for Windows' bash, for running smk's Windows build on Linux. Debian trixie's Wine
# 10 runs the Windows calls Zig's standard library makes; older releases lack some of them.
#
FROM debian:trixie-20261123-slim
RUN apt-get update -qq \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
        wine64=10.0~repack-6 ca-certificates curl p7zip-full > /dev/null
ENV WINEDEBUG=-all WINEPREFIX=/wine PATH=/usr/lib/wine:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN wine64 wineboot --init
RUN curl -fsSL -o /tmp/git.7z.exe \
        https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/PortableGit-2.56.1.2-64-bit.7z.exe \
    && mkdir -p /git \
    && 7z x -y -o/git /tmp/git.7z.exe > /dev/null \
    && rm /tmp/git.7z.exe
