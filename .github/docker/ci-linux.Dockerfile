# Prebuilt Linux CI image for the jobs that really need a native Flutter
# toolchain (flutter test, flutter build linux, Linux packaging).
#
# Published as ghcr.io/ssbcontestrunner/ci-linux:22.04 by
# .github/workflows/ci-linux-image.yml. Using a container removes every
# runtime `apt-get` from those jobs: the headers and tools already exist in the
# image, so a slow or unreachable Ubuntu mirror can no longer fail CI
# (docs/design/ci_linux_deps_zero_apt_design.md).
#
# Ubuntu 22.04 is deliberate: it fixes the glibc 2.35 / GLIBCXX_3.4.30 floor
# promised by the Linux release (issue #23) for tests, compilation and
# packaging alike.
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

# Three groups of packages:
#   1. Actions plumbing: checkout clones the assets submodule over HTTPS and
#      subosito/flutter-action unpacks the SDK cache (curl/git/tar/xz/zip).
#      jq is non-optional for that action: setup.sh checks for it before
#      parsing any input and uses it to read the version from .fvmrc.
#   2. The Flutter Linux toolchain (docs.flutter.dev/platform-integration/linux).
#   3. The makers fastforge drives: dpkg-deb, appimagetool (itself an AppImage
#      run with APPIMAGE_EXTRACT_AND_RUN=1) and the zip maker.
#   4. Coverage tooling: lcov/genhtml render the HTML coverage artifact and
#      gnupg lets codecov-action verify the CLI it downloads. Installing them
#      here keeps business CI at zero runtime `apt-get`
#      (docs/design/ci_coverage_and_static_analysis_design.md §4.4).
#
# Deliberately absent:
#   - Any JDK: the Android-only libdartjni.so scans libjvm.so on hosts that have
#     one, which used to pull ~24 MB into the AppImage (trim-appimage-libjvm.sh).
#   - libfuse2: containers have no /dev/fuse, so appimagetool runs extracted.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        -o Acquire::Retries=3 \
        -o Acquire::ForceIPv4=true \
        ca-certificates \
        curl \
        git \
        gnupg \
        jq \
        gzip \
        tar \
        unzip \
        xz-utils \
        zip \
        zstd \
        build-essential \
        clang \
        cmake \
        ninja-build \
        pkg-config \
        libstdc++-12-dev \
        libgtk-3-dev \
        libx11-dev \
        libxi-dev \
        liblzma-dev \
        dpkg-dev \
        fakeroot \
        desktop-file-utils \
        patchelf \
        file \
        lcov \
    && rm -rf /var/lib/apt/lists/*
