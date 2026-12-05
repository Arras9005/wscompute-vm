#!/usr/bin/env bash
# Linux release builder. Requires Zig 0.14.1, GNU make, CMake, Ninja and Python 3.
# Run with either tool name to build one standalone, CPU-only macOS CLI for
# Intel (amd64, the default) or Apple silicon (arm64).
set -euo pipefail
kind=${1:?usage: build-mac-document-tools.sh mutool|whisper-cli output-directory [amd64|arm64]}
dest=$(mkdir -p "${2:?output directory required}" && cd "$2" && pwd)
arch=${3:-amd64}
here=$(cd "$(dirname "$0")" && pwd)
[[ $(zig version) == 0.14.1 ]]
case "$arch" in
    amd64) zig_target=x86_64-macos.15.0 cmake_processor=x86_64 neon=() ;;
    # Zig ad-hoc signs arm64 Mach-O output, which Apple silicon requires.
    arm64) zig_target=aarch64-macos.15.0 cmake_processor=arm64 neon=(HAVE_NEON=yes) ;;
    *) echo "unknown architecture: $arch" >&2; exit 2 ;;
esac
case "$kind" in
    mutool)
        id=mutool-1.28.5-darwin-$arch
        digest=98a5c10cda20c3992cdf76ff6b2a1149c32bd79cc796d3f703230b1185b7e934
        url=https://github.com/ArtifexSoftware/mupdf-downloads/releases/download/1.28.5/mupdf-1.28.5-source.tar.gz
        ;;
    whisper-cli)
        id=whisper-1.8.2-darwin-$arch
        digest=ec8e33f4c838ed459ad0a23da255c0262f150a6f54839a17e504ddf1495305d5
        url=https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/4979e04f5dcaccb36057e059bbaed8a2f5288315
        ;;
    *) echo "unknown tool: $kind" >&2; exit 2 ;;
esac
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
curl -fsSL --retry 3 "$url" -o source.tar.gz
echo "$digest  source.tar.gz" | sha256sum -c -
mkdir source
tar -xzf source.tar.gz --strip-components=1 -C source

# CMake and make both require a single executable pathname for the archiver.
for cmd in cc c++ ar ranlib; do
    case "$cmd" in
        ar|ranlib) target= ;;
        *) target="-target $zig_target -mcpu=baseline" ;;
    esac
    printf '#!/bin/sh\nexec zig %s %s "$@"\n' "$cmd" "$target" >"$work/$cmd"
    chmod +x "$cmd"
done
jobs=${CMAKE_BUILD_PARALLEL_LEVEL:-2}
if [[ $kind == mutool ]]; then
    # Embed the upstream font bytes directly in Mach-O to avoid first creating
    # huge intermediate C files. Export exactly the symbols used by hexdump.sh.
    cat >embed-resource <<'SH'
#!/bin/sh
set -eu
symbol=__binary_$(basename "$1" | tr '.-' '__')
printf '.const\n.globl %s\n%s:\n.incbin "%s"\nLend:\n.byte 0\n.p2align 2\n.globl %s_size\n%s_size:\n.long Lend - %s\n' "$symbol" "$symbol" "$1" "$symbol" "$symbol" "$symbol" |
    ../cc -x assembler -c -o "$2" -
SH
    chmod +x embed-resource
    cat >resources.mk <<'MAKEFILE'
RESOURCE_OBJECTS := $(addprefix $(OUT)/generated/,$(addsuffix .o,$(FONT_BIN) $(HYPH_BIN)))
$(RESOURCE_OBJECTS): $(OUT)/generated/%.o: %
	@mkdir -p $(dir $@)
	@../embed-resource "$<" "$@"
MAKEFILE
    cd source
    make -f Makefile -f ../resources.mk -j"$jobs" CC="$work/cc" CXX="$work/c++" \
        AR="$work/ar" RANLIB="$work/ranlib" OS=Darwin OUT="$work/build" \
        XCFLAGS='-g0 -O1' XLDFLAGS=-s build=release tesseract=yes shared=no \
        USE_SYSTEM_LIBS=no HAVE_GLUT=no HAVE_X11=no HAVE_LIBCRYPTO=no HAVE_OBJCOPY=no HAVE_LIBDL=no "${neon[@]}" \
        TESSERACT_LIBS=-lc++ "$work/build/mutool"
    binary="$work/build/mutool"
else
    cmake -S source -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=Darwin \
        -DCMAKE_SYSTEM_PROCESSOR=$cmake_processor -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_OSX_SYSROOT= \
        -DCMAKE_C_COMPILER="$work/cc" -DCMAKE_CXX_COMPILER="$work/c++" -DCMAKE_AR="$work/ar" -DCMAKE_RANLIB="$work/ranlib" \
        "-DCMAKE_C_FLAGS=-ffile-prefix-map=$work/source=src" "-DCMAKE_CXX_FLAGS=-ffile-prefix-map=$work/source=src" \
        -DCMAKE_EXE_LINKER_FLAGS=-s -DCMAKE_SKIP_RPATH=ON -DCMAKE_INSTALL_NAME_TOOL=/bin/false \
        -DBUILD_SHARED_LIBS=OFF -DGGML_STATIC=OFF -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF -DGGML_BACKEND_DL=OFF \
        -DGGML_SSE42=OFF -DGGML_AVX=OFF -DGGML_AVX2=OFF -DGGML_BMI2=OFF -DGGML_F16C=OFF -DGGML_FMA=OFF \
        -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_BUILD_EXAMPLES=ON \
        -DGGML_METAL=OFF -DGGML_ACCELERATE=OFF -DGGML_BLAS=OFF -DWHISPER_SDL2=OFF -DGGML_CCACHE=OFF
    cmake --build build --target whisper-cli --parallel "$jobs"
    binary="$work/build/bin/whisper-cli"
fi
python3 "$here/pack-mac-tool.py" "$binary" "$dest/$id.zip"
