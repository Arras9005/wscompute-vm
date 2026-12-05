#!/bin/bash
# 在苹果芯片 macOS 上实测固定任务工具，每一组都跑完再汇总：
#   MuPDF：签名、HTML 排成带中文的 PDF、合并、渲染 PNG、中文 OCR（和算力站同样的参数）
#   Whisper：签名、英文听写（和算力站同样的参数）
#   FFmpeg 9.1 arm64：构建者签名、OpenH264 编码、libass 字幕（算力站在 Mac 上选的中文字体）、AAC、响度测量、抽帧
# 用法：verify-apple-silicon.sh <工具 ZIP 目录> <日志目录>
# macOS 自带 bash 3.2：变量后面紧跟非 ASCII 字符时一律写成 ${var}。
set -u
dist=$(cd "$1" && pwd)
logs=$(mkdir -p "$2" && cd "$2" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
. "${here}/pins"
log="${logs}/verify.txt"
if [ "$(uname -m)" != arm64 ]; then
    echo "不是苹果芯片：$(uname -m)" | tee "${log}"
    exit 1
fi
work=$(mktemp -d)
cd "${work}"
sw_vers >"${log}" 2>&1

fetch() {
    curl -fsSL --retry 3 -o "$3" "$1"
    echo "$2  $3" | shasum -a 256 -c -
}

mupdf() {
    mkdir mupdf && cd mupdf
    ditto -x -k "${dist}/mutool-1.28.5-darwin-arm64.zip" .
    chmod +x mutool
    file mutool
    otool -L mutool
    codesign --verify --strict --verbose=2 mutool
    { ./mutool -v 2>&1 || true; } | sed -n 1p
    # 算力站的 PDF 任务都用 mutool run 跑脚本
    printf 'var d = new PDFDocument(); print("JavaScript " + d.countPages());\n' >probe.js
    ./mutool run probe.js | tee js.txt
    grep -qx 'JavaScript 0' js.txt
    printf '<html><body><h1>本地算力站</h1><p>识别测试：苹果芯片</p></body></html>' >zh.html
    ./mutool convert -o zh.pdf zh.html
    ./mutool merge -o merged.pdf zh.pdf zh.pdf
    ./mutool show merged.pdf trailer/Root/Pages/Count | tee count.txt
    grep -qx 2 count.txt
    ./mutool draw -r 144 -o page%d.png merged.pdf 1-2
    cp page1.png "${logs}/mupdf-page1.png"
    fetch "${tessdata_url}" "${tessdata_sha}" chi_sim.traineddata
    ./mutool draw -F ocr.txt -o out.txt -t chi_sim -d . -r 144 -w 4096 -h 4096 zh.pdf 1
    cp out.txt "${logs}/mupdf-ocr.txt"
    cat out.txt
    # chi_sim 常在汉字之间留空格
    tr -d ' ' <out.txt | grep -q 识别
}

whisper() {
    mkdir whisper && cd whisper
    ditto -x -k "${dist}/whisper-1.8.2-darwin-arm64.zip" .
    chmod +x whisper-cli
    file whisper-cli
    otool -L whisper-cli
    codesign --verify --strict --verbose=2 whisper-cli
    fetch "${whisper_model_url}" "${whisper_model_sha}" ggml-small-q5_1.bin
    say -o speech.aiff "The quick brown fox jumps over the lazy dog."
    afconvert -f WAVE -d LEI16@16000 -c 1 speech.aiff audio.wav
    time ./whisper-cli -m ggml-small-q5_1.bin -ng -l en -t 3 -otxt -of transcript -f audio.wav
    cp transcript.txt "${logs}/whisper-transcript.txt"
    cat transcript.txt
    grep -qi fox transcript.txt
}

ffmpeg_arm64() {
    mkdir ffmpeg && cd ffmpeg
    fetch "${ffmpeg_url}" "${ffmpeg_zip_sha}" ffmpeg.zip
    ditto -x -k ffmpeg.zip x
    shasum -a 256 x/ffmpeg
    ls -l x/ffmpeg
    file x/ffmpeg
    otool -L x/ffmpeg
    codesign --verify --strict --verbose=2 x/ffmpeg
    codesign -dv x/ffmpeg 2>&1 | grep -E 'Identifier|TeamIdentifier|Runtime|flags'
    x/ffmpeg -hide_banner -version | sed -n 1,3p
    x/ffmpeg -hide_banner -encoders 2>/dev/null | grep -E ' (libopenh264|aac) '
    x/ffmpeg -hide_banner -filters 2>/dev/null | grep -E ' (subtitles|loudnorm|aresample) '
    # 和算力站一样先用系统字体文件夹里的黑体，再退到 PingFang
    mkdir fonts
    family='Heiti SC'
    if [ -f '/System/Library/Fonts/STHeiti Light.ttc' ]; then
        cp '/System/Library/Fonts/STHeiti Light.ttc' fonts/subtitle.ttc
    else
        cp "$(ls /System/Library/AssetsV2/com_apple_MobileAsset_Font*/*.asset/AssetData/PingFang.ttc | head -1)" fonts/subtitle.ttc
        family='PingFang SC'
    fi
    printf '1\n00:00:00,000 --> 00:00:01,800\n字幕测试 Subtitle test\n' >captions.srt
    x/ffmpeg -hide_banner -nostdin -f lavfi -i testsrc2=size=640x360:rate=30 \
        -f lavfi -i sine=frequency=440:sample_rate=48000 -t 2 \
        -vf "subtitles=filename=captions.srt:fontsdir=fonts:force_style='Fontname=${family},Fontsize=24,Outline=1.4,Shadow=0,MarginV=12',pad=ceil(iw/2)*2:ceil(ih/2)*2" \
        -c:v libopenh264 -b:v 2M -pix_fmt yuv420p -threads 2 -c:a aac -b:a 160k -movflags +faststart burned.mp4
    x/ffmpeg -hide_banner -nostdin -i burned.mp4 -af loudnorm=I=-16:LRA=11:TP=-2:print_format=summary -f null - 2>&1 | tail -14
    x/ffmpeg -hide_banner -nostdin -ss 1 -i burned.mp4 -frames:v 1 frame.png
    cp frame.png "${logs}/ffmpeg-subtitle-frame.png"
    x/ffmpeg -hide_banner -nostdin -i burned.mp4 -ac 1 -ar 16000 -c:a pcm_s16le audio16k.wav
}

failed=
for group in mupdf whisper ffmpeg_arm64; do
    echo "== ${group}" >>"${log}"
    (
        cd "${work}"
        set -e -o pipefail
        "${group}"
    ) >>"${log}" 2>&1
    rc=$?
    echo "== ${group} 结果 ${rc}" >>"${log}"
    echo "${group}=${rc}" >>"${logs}/groups.txt"
    [ "${rc}" = 0 ] || failed="${failed} ${group}"
done
cat "${logs}/groups.txt"
if [ -n "${failed}" ]; then
    echo "没过：${failed}"
    exit 1
fi
