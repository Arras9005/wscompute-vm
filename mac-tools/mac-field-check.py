"""在隔离区对配对的 Mac 跑一遍 ① 全部固定任务并核对结果（Intel 和苹果芯片都适用）。

用法：python3 mac-field-check.py --站 1 [--版本 1.6.5]
只需要隔离区里装好的 pc 和网络（首次下载工具、测试语音）。有 Pillow 时多核对几处像素，没有也能跑。
样本内嵌在本文件里；结束后删掉本次样本和成果。
"""
import argparse
import base64
import csv
import hashlib
import io
import json
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request
import uuid
import wave
import xml.etree.ElementTree as ET
import zipfile
import zlib
from pathlib import Path

VOICE = ('https://raw.githubusercontent.com/ggml-org/whisper.cpp/'
         '4979e04f5dcaccb36057e059bbaed8a2f5288315/samples/jfk.wav')
VOICE_SHA = '59dfb9a4acb36fe2a2affc14bacbee2920ff435cb13cc314a08c13f66ba7860e'

try:
    from PIL import Image as PILImage
except ImportError:
    PILImage = None


def require(condition, message):
    if not condition:
        raise ValueError(message)


class StationUnavailable(RuntimeError):
    pass


class Img:
    """PNG 用 Pillow 或自带的解码；JPEG 只读尺寸（没有 Pillow 时）。"""

    def __init__(self, data):
        self.data = data
        if PILImage is not None:
            with PILImage.open(io.BytesIO(data)) as img:
                self.format, self.size = img.format, img.size
                self._rgba = img.convert('RGBA')
                self._rgba.load()
            return
        self._rgba = None
        if data[:8] == b'\x89PNG\r\n\x1a\n':
            self.format = 'PNG'
            self.size, self._px = _png(data)
        elif data[:2] == b'\xff\xd8':
            self.format, self.size, self._px = 'JPEG', _jpeg_size(data), None
        else:
            raise ValueError('读不懂的图片格式')

    def pixel(self, x, y):
        """(R, G, B, A)；JPEG 且没有 Pillow 时返回 None。"""
        if self._rgba is not None:
            return self._rgba.getpixel((x, y))
        if self._px is None:
            return None
        return self._px[y * self.size[0] + x]

    def pixels(self):
        if self._rgba is not None:
            return list(self._rgba.getdata())
        return self._px


def _png(data):
    pos, idat, head = 8, b'', None
    while pos < len(data):
        n, kind = struct.unpack('>I4s', data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if kind == b'IHDR':
            head = struct.unpack('>IIBBBBB', body)
        elif kind == b'IDAT':
            idat += body
        elif kind == b'IEND':
            break
    w, h, depth, ctype, _, _, interlace = head
    channels = {0: 1, 2: 3, 4: 2, 6: 4}.get(ctype)
    require(depth == 8 and interlace == 0 and channels, f'PNG 格式 {head} 需要 Pillow 才能核对')
    raw, stride, out, prev, i = zlib.decompress(idat), w * channels, [], bytearray(w * channels), 0
    for _ in range(h):
        f, line = raw[i], bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - channels] if x >= channels else 0
            b = prev[x]
            c = prev[x - channels] if x >= channels else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + ((a + b) >> 1)) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc_ = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc_ else b if pb <= pc_ else c)) & 255
        for x in range(0, stride, channels):
            v = line[x:x + channels]
            out.append((v[0], v[0], v[0], 255) if channels == 1 else (v[0], v[0], v[0], v[1]) if channels == 2
                       else (v[0], v[1], v[2], 255) if channels == 3 else tuple(v))
        prev = line
    return (w, h), out


def _jpeg_size(data):
    pos = 2
    while pos < len(data):
        marker, length = data[pos + 1], struct.unpack('>H', data[pos + 2:pos + 4])[0]
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            h, w = struct.unpack('>HH', data[pos + 5:pos + 9])
            return w, h
        pos += 2 + length
    raise ValueError('JPEG 没有尺寸')


# 样本：envBuilder 的 project/compute/station/testdata（视频带声音 2 秒、透明 PNG、中文 OCR 图、两页 PDF）
FIXTURES = {
    'video-audio.mp4': (
        'AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAc2bW9vdgAAAGxtdmhkAAAAAAAAAAAAAAAAAAAD6AAAB9AAAQAAAQAA'
        'AAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAA'
        'AoB0cmFrAAAAXHRraGQAAAADAAAAAAAAAAAAAAABAAAAAAAAB9AAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAA'
        'AAAAAAAAAAAAAABAAAAAAUAAAADwAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAAAfQAAAAAAABAAAAAAH4bWRpYQAAACBtZGhk'
        'AAAAAAAAAAAAAAAAAABAAAAAgABVxAAAAAAALWhkbHIAAAAAAAAAAHZpZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAABo21p'
        'bmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAWNzdGJsAAAAr3N0c2QA'
        'AAAAAAAAAQAAAJ9hdmMxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAUAA8ABIAAAASAAAAAAAAAABEExhdmMgbGlib3BlbmgyNjQA'
        'AAAAAAAAAAAAAAAAAAAAGP//AAAAJWF2Y0MBQsAU/+EADmdCwBSMaBQfMBAeEQjUAQAEaM48gAAAABBwYXNwAAAAAQAAAAEAAAAU'
        'YnRydAAAAAAAAAVcAAAFXAAAABhzdHRzAAAAAAAAAAEAAAAIAAAQAAAAABRzdHNzAAAAAAAAAAEAAAABAAAAHHN0c2MAAAAAAAAA'
        'AQAAAAEAAAABAAAAAQAAADRzdHN6AAAAAAAAAAAAAAAIAAAA/QAAAAwAAAANAAAADQAAAA0AAAANAAAADQAAAA0AAAAwc3RjbwAA'
        'AAAAAAAIAAAIJgAAEYIAABmpAAAhsAAAKVQAADFQAAA5bgAAQY8AAAQFdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAgAAAAAA'
        'AAfQAAAAAAAAAAAAAAABAQAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAJGVkdHMAAAAc'
        'ZWxzdAAAAAAAAAABAAAH0AAABAAAAQAAAAADfW1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAAAu4AAAXsAVcQAAAAAAC1oZGxyAAAA'
        'AAAAAABzb3VuAAAAAAAAAAAAAAAAU291bmRIYW5kbGVyAAAAAyhtaW5mAAAAEHNtaGQAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYA'
        'AAAAAAAAAQAAAAx1cmwgAAAAAQAAAuxzdGJsAAAAfnN0c2QAAAAAAAAAAQAAAG5tcDRhAAAAAAAAAAEAAAAAAAAAAAABABAAAAAA'
        'u4AAAAAAADZlc2RzAAAAAAOAgIAlAAIABICAgBdAFQAAAAAA/SQAAP0kBYCAgAURiFblAAaAgIABAgAAABRidHJ0AAAAAAAA/SQA'
        'AP0kAAAAIHN0dHMAAAAAAAAAAgAAAF4AAAQAAAAAAQAAAwAAAABMc3RzYwAAAAAAAAAFAAAAAQAAAAEAAAABAAAAAgAAAAwAAAAB'
        'AAAABQAAAAsAAAABAAAABgAAAAwAAAABAAAACQAAAAsAAAABAAABkHN0c3oAAAAAAAAAAAAAAF8AAADAAAAA6wAAAJ4AAACgAAAA'
        'owAAAMYAAADUAAAAxQAAALgAAACWAAAAsQAAAKYAAACPAAAAjQAAAOcAAAC/AAAAnAAAAJUAAAC1AAAAywAAAIoAAACLAAAAnQAA'
        'AMMAAADCAAAA0gAAALYAAAC5AAAApAAAAKwAAACVAAAAmAAAAJ8AAACUAAAArgAAAKgAAACzAAAArwAAAK8AAACYAAAAzAAAAL8A'
        'AAClAAAAtwAAAKQAAAC+AAAAqwAAAK0AAAC1AAAAiAAAAJAAAADAAAAAqQAAAKUAAADGAAAAmwAAALYAAACwAAAAvgAAAI8AAACu'
        'AAAAiwAAAKQAAADTAAAArQAAAJ0AAACYAAAAxgAAAJYAAACwAAAAnQAAANYAAACuAAAAoQAAAKYAAAC3AAAApgAAALYAAACvAAAA'
        'pQAAAKsAAAC1AAAAsQAAAKcAAACmAAAAwwAAAIQAAACTAAAAnwAAAN0AAACnAAAAtwAAAKIAAACHAAAAlAAAADRzdGNvAAAAAAAA'
        'AAkAAAdmAAAJIwAAEY4AABm2AAAhvQAAKWEAADFdAAA5ewAAQZwAAAAac2dwZAEAAAByb2xsAAAAAgAAAAH//wAAABxzYmdwAAAA'
        'AHJvbGwAAAABAAAAXwAAAAEAAAA9dWR0YQAAADVtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABtZGlyYXBwbAAAAAAAAAAAAAAAAAhp'
        'bHN0AAAACGZyZWUAAEFVbWRhdN4CAExhdmM2Mi4yOC4xMDMAAmiqWenwTQsLWpl/t9+t6vzet3LSq1Ukd1TUkiQIJumG5sVp62ey'
        'rpA6u4JZJmbhAc9eNUtJorjPei9e4nWu09G4HbvPexek8quNmrM9iblZblZblO1rG4q42a42asz07WrLap2tTtafWz62fWylUpXG'
        'VzV+avyls+torUVqbGZjMxmZ0VqK1FaizpsZmMzGZKitRWorUUomMzGkmkoeiSaRqmqaSaSiSh6JJpGqbgAAAPlluAAEF4jFAAEF'
        'GOAAcjgACBvJycnJycnJycnJycnJycnJycnJ1ddddddddddddddddddddXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX'
        'XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX'
        'XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXUld'
        'dddddddddddddddddeABNJja2T3WUNNMJsoabEtZipnt9Xq21qXb/8OP8+wXq7//scf79Bern/9v4/XiC71Y2p2asDoB9LzzKOss'
        '9/jyHHQT1Tc8xplqcTFTtafU7ps1VKXbr/k/GflOib14JCQkJvZhISEnHcJCQk5Mt3cJCQk4tp3cJCSoTNk7v/Lx/DDslEFG6EOd'
        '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'
        'm0ZtGbRm0ZtGbRw='
    ),
    'alpha.png': (
        'iVBORw0KGgoAAAANSUhEUgAAACgAAAAeCAYAAABe3VzdAAAARUlEQVR4nOzOQQ2AQBDAwA3Bvy5ccSK695sR0PSdbd/8m7lnM3aD'
        'wcpgZbAyWBmsDFYGK4OVwcpgZbAyWBmsDFYnAAD//3hfAgb6bFlbAAAAAElFTkSuQmCC'
    ),
    'model-ocr-zh.png': (
        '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'
    ),
    'pdf-a.pdf': (
        'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUg'
        'L1BhZ2VzIC9LaWRzIFszIDAgUiA1IDAgUl0gL0NvdW50IDIgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVu'
        'dCAyIDAgUiAvTWVkaWFCb3ggWzAgMCAyMDAgMTAwXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA3IDAgUiA+PiA+PiAvQ29u'
        'dGVudHMgNCAwIFIgPj4KZW5kb2JqCjQgMCBvYmoKPDwgL0xlbmd0aCAzNyA+PgpzdHJlYW0KQlQgL0YxIDE4IFRmIDIwIDQwIFRk'
        'IChBbHBoYS0xKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCjUgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVk'
        'aWFCb3ggWzAgMCAyMDAgMTAwXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA3IDAgUiA+PiA+PiAvQ29udGVudHMgNiAwIFIg'
        'Pj4KZW5kb2JqCjYgMCBvYmoKPDwgL0xlbmd0aCAzNyA+PgpzdHJlYW0KQlQgL0YxIDE4IFRmIDIwIDQwIFRkIChBbHBoYS0yKSBU'
        'aiBFVAplbmRzdHJlYW0KZW5kb2JqCjcgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm9udCAvSGVs'
        'dmV0aWNhID4+CmVuZG9iagp4cmVmCjAgOAowMDAwMDAwMDAwIDY1NTM1IGYgCjAwMDAwMDAwMDkgMDAwMDAgbiAKMDAwMDAwMDA1'
        'OCAwMDAwMCBuIAowMDAwMDAwMTIxIDAwMDAwIG4gCjAwMDAwMDAyNDcgMDAwMDAgbiAKMDAwMDAwMDMzNCAwMDAwMCBuIAowMDAw'
        'MDAwNDYwIDAwMDAwIG4gCjAwMDAwMDA1NDcgMDAwMDAgbiAKdHJhaWxlcgo8PCAvU2l6ZSA4IC9Sb290IDEgMCBSID4+CnN0YXJ0'
        'eHJlZgo2MTcKJSVFT0YK'
    ),
}


def run(args):
    def pc(*cmd):
        result = subprocess.run([args.pc, '--站', str(args.station), *map(str, cmd)],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding='utf-8')
        if result.returncode == 3:
            raise StationUnavailable(result.stdout.strip())
        if result.returncode:
            raise ValueError(result.stdout.strip())
        return result.stdout

    def check_station():
        state = json.loads(pc('status', '--json'))
        if not (state.get('online') and state.get('version') == args.version
                and not state.get('paused') and 'task' in state.get('effective', [])):
            raise StationUnavailable(f'需要 {args.station} 号在线、版本 {args.version}、① 已开启。当前：'
                                     f'在线 {state.get("online")}，版本 {state.get("version")}，'
                                     f'已开 {state.get("effective")}，暂停 {state.get("paused")}')
        return state

    state = check_station()
    print(f'{args.station} 号：版本 {state.get("version")}，更新目标 {state.get("update_target")}，'
          f'{"有" if PILImage else "没有"} Pillow', flush=True)
    remote = '项目/Mac核对-' + uuid.uuid4().hex[:12]
    outputs, failures = [], []
    with tempfile.TemporaryDirectory(prefix='mac-check-') as tmp:
        root = Path(tmp) / 'samples'
        root.mkdir()
        for name, data in FIXTURES.items():
            (root / name).write_bytes(base64.b64decode(data))
        (root / 'sum.csv').write_text('amount\n12\n5\n', encoding='utf-8')
        (root / 'report.md').write_text('# 销量报告\n\n合计十七。\n', encoding='utf-8')
        (root / 'sample.srt').write_text('1\n00:00:00,500 --> 00:00:01,500\nMac subtitles\n', encoding='utf-8')
        (root / 'chinese.srt').write_text('1\n00:00:00,250 --> 00:00:00,750\n山\n\n'
                                         '2\n00:00:01,000 --> 00:00:01,500\n水\n', encoding='utf-8')
        with (root / 'edit.csv').open('w', encoding='utf-8', newline='') as stream:
            writer = csv.writer(stream)
            writer.writerow(['源视频', '起点', '时长'])
            writer.writerows([[remote + '/video-audio.mp4', '1', '0.5'],
                              [remote + '/video-audio.mp4', '0', '0.5']])
        pc('put', '-r', root, remote)
        print('本次样本放在', remote, flush=True)

        def source(name):
            return remote + '/' + name

        def produce(task, label, prefix, suffix, *params):
            out = pc('run', task, *params)
            jobs = re.findall(r'^([a-z2-7]{26})  ' + re.escape(task) + r'  已完成(?:  .*|)$', out, re.M)
            require(len(jobs) == 1, f'{task} 没有唯一的完成编号。{out}')
            path = f'成果/{prefix}-{jobs[0]}.{suffix}'
            require(f'{label}：{path}' in out.splitlines(), f'{task} 返回路径与编号不符。{out}')
            outputs.append(path)
            return path

        def get(path):
            dest = Path(tmp) / Path(path).name
            pc('get', path, dest)
            return dest

        def image(path):
            return Img(Path(path).read_bytes())

        def builtin():
            pc('run', '自检')
            check = pc('run', '文件校验', source('pdf-a.pdf'))
            require(hashlib.sha256(base64.b64decode(FIXTURES['pdf-a.pdf'])).hexdigest() in check, f'文件校验不符。{check}')
            packed = produce('ZIP打包', 'ZIP', 'packed', 'zip', source('alpha.png'), source('pdf-a.pdf'))
            with zipfile.ZipFile(get(packed)) as archive:
                require(sorted(archive.namelist()) == ['alpha.png', 'pdf-a.pdf'], 'ZIP 打包内容不符')

        def tables():
            pc('run', '工具自检')
            require('数据行数：2' in pc('run', '表格概览', source('sum.csv')), '表格数据行数不符')
            stats = pc('run', '表格统计', source('sum.csv'))
            require('数据行数：2' in stats and '最小 "5"' in stats and '最大 "12"' in stats, '表格统计行数或范围不符')
            workbook = get(produce('表格转Excel', 'Excel', 'sheet', 'xlsx', source('sum.csv')))
            with zipfile.ZipFile(workbook) as archive:
                sheet = ET.fromstring(archive.read('xl/worksheets/sheet1.xml'))
            cells = {c.get('r'): c.findtext('{*}v') for c in sheet.findall('.//{*}c')}
            require(cells.get('A2') == '12' and cells.get('A3') == '5', 'Excel 数字单元格不符')
            result = produce('表格查询', '结果', 'query', 'csv', source('sum.csv'), 'SELECT sum(amount) AS total FROM 表')
            with get(result).open(encoding='utf-8-sig', newline='') as stream:
                require(list(csv.reader(stream)) == [['total'], ['17']], '查询结果不是合计 17')

        def word():
            doc = get(produce('文档转Word', 'Word', 'doc', 'docx', source('report.md')))
            with zipfile.ZipFile(doc) as archive:
                require('合计十七。' in archive.read('word/document.xml').decode(), 'Word 正文不符')

        video = source('video-audio.mp4')

        def inspect_video():
            info = pc('run', '视频信息', video)
            require('320 × 240' in info and '00:00:02.000' in info and '视频编码：AVC' in info, info)

        def encode():
            clip = produce('视频截取', '视频', 'clip', 'mp4', video, '0', '1')
            frame = produce('视频抽帧', '图片', 'frame', 'png', clip, '0.5')
            require(image(get(frame)).size == (320, 240), '抽帧尺寸不符')

        def subtitles():
            burned = produce('字幕直显', '视频', 'burned', 'mp4', video, source('chinese.srt'))
            masks = []
            for pos in ('0.5', '1.25', '1.75'):
                frame = produce('视频抽帧', '图片', 'frame', 'png', burned, pos)
                pixels = image(get(frame)).pixels()
                masks.append({i for i, p in enumerate(pixels) if min(p[:3]) > 180})
            first, second, background = masks
            first, second = first - background, second - background
            require(min(len(first), len(second)) > 8, '中文字幕区间没有可见笔画')
            require(len(first ^ second) > 0.15 * len(first | second), '山和水的字形相同，可能缺少中文字体')

        def check_duration(path, expected):
            info = pc('run', '视频信息', path)
            match = re.search(r'时长：00:00:(\d{2}\.\d{3})', info)
            require(match and abs(float(match.group(1)) - expected) < 0.15, f'期望约 {expected} 秒。{info}')

        def join_and_edit():
            check_duration(produce('视频拼接', '视频', 'joined', 'mp4', video, video), 4)
            check_duration(produce('按剪辑单渲染', '视频', 'edit', 'mp4', source('edit.csv')), 1)

        def video_outputs():
            for task, prefix in [('视频转码', 'convert'), ('视频预览', 'preview')]:
                check_duration(produce(task, '视频', prefix, 'mp4', video), 2)
            sheet = image(get(produce('视频缩略图', '图片', 'thumbs', 'jpg', video)))
            require(sheet.format == 'JPEG' and sheet.size == (984, 744), f'缩略图尺寸 {sheet.size}')
            soft = get(produce('加字幕', '视频', 'subtitle', 'mp4', video, source('sample.srt'), 'eng'))
            contents = soft.read_bytes()
            require(b'tx3g' in contents and b'Mac subtitles' in contents, '缺少可选字幕轨或字幕内容')

        def audio():
            extracted = produce('提取音频', '音频', 'audio', 'm4a', video)
            normalized = produce('响度统一', '成果', 'loudness', 'm4a', extracted)
            parts = get(produce('音频切分', '成果', 'split', 'zip', normalized, '0.5', '1.5'))
            with zipfile.ZipFile(parts) as archive:
                names = archive.namelist()
                require(names == ['01.wav', '02.wav', '03.wav'], '音频切分文件列表不符')
                frames = []
                for name in names:
                    with wave.open(io.BytesIO(archive.read(name))) as segment:
                        require((segment.getframerate(), segment.getnchannels(), segment.getsampwidth()) ==
                                (48000, 2, 2), '切分后的采样格式不符')
                        frames.append(segment.getnframes())
                require(frames[:2] == [24000, 48000] and 0 < frames[2] < 48000, f'切点不符 {frames}')

        def images():
            original = source('alpha.png')
            resized = image(get(produce('图片改尺寸', '图片', 'image', 'png', original, '20')))
            require(resized.size == (20, 15) and resized.pixel(1, 1)[3] == 0, 'PNG 尺寸或透明度不符')
            converted = image(get(produce('图片转格式', '图片', 'image', 'jpg', original, 'jpg')))
            white = converted.pixel(2, 2)
            require(converted.format == 'JPEG' and (white is None or min(white[:3]) > 240), 'JPEG 透明区未转为白色')
            crop = image(get(produce('图片裁剪', '图片', 'image', 'png', original, '24', '4', '8', '8')))
            require(crop.size == (8, 8) and crop.pixel(3, 3)[:3] == (0, 200, 0), '裁剪位置或尺寸不符')

        def upscale():
            result = image(get(produce('图片放大', '图片', 'upscale', 'png', source('alpha.png'))))
            require(result.size == (120, 90), f'放大尺寸 {result.size}')

        def pdf():
            doc = get(produce('文档转PDF', 'PDF', 'doc', 'pdf', source('report.md')))
            require(doc.read_bytes().startswith(b'%PDF-'), '输出文件缺 PDF 标头')
            pages = get(produce('PDF转图片', '图片包', 'pdf-images', 'zip', source('pdf-a.pdf'), '2,1,2'))
            with zipfile.ZipFile(pages) as archive:
                require(archive.namelist() == ['01.png', '02.png', '03.png'], 'PDF 栅格页序不符')
                first, second, third = (archive.read(p) for p in archive.namelist())
                require(first == third and first != second, 'PDF 页重排内容不符')
            merged = produce('PDF合并', 'PDF', 'merged', 'pdf', source('pdf-a.pdf'), source('pdf-a.pdf'))
            selected = produce('PDF拆分', 'PDF', 'pages', 'pdf', merged, '4,1')
            rendered = get(produce('PDF转图片', '图片包', 'pdf-images', 'zip', selected))
            with zipfile.ZipFile(rendered) as archive:
                require(archive.namelist() == ['01.png', '02.png'], '拆分后应有两页')
                for name, expected in [('01.png', first), ('02.png', second)]:
                    actual, reference = Img(archive.read(name)), Img(expected)
                    require(actual.size == reference.size and actual.pixels() == reference.pixels(), '合并、拆分页序不符')

        def ocr():
            txt = get(produce('OCR文字识别', '文字', 'ocr', 'txt', source('model-ocr-zh.png')))
            require('本地算力站文字识别' in ''.join(txt.read_text(encoding='utf-8').split()), 'OCR 文字不符')

        def speech():
            with urllib.request.urlopen(VOICE, timeout=60) as stream:
                data = stream.read(352079)
            require(len(data) == 352078 and hashlib.sha256(data).hexdigest() == VOICE_SHA, '测试语音 SHA-256 不符')
            sample = root / 'speech.wav'
            sample.write_bytes(data)
            pc('put', sample, source(sample.name))
            path = produce('语音转文字', '文字', 'transcript', 'txt', source(sample.name), 'en')
            text = ''.join(get(path).read_text(encoding='utf-8').lower().split())
            require('whatyourcountrycandoforyou' in text and 'whatyoucandoforyourcountry' in text, '转录正文不符')

        checks = [('自检、文件校验和 ZIP', builtin), ('表格', tables), ('Word', word), ('视频信息', inspect_video),
                  ('截取和抽帧', encode), ('视频转码、预览、缩略图和可选字幕', video_outputs),
                  ('视频拼接和剪辑单', join_and_edit), ('音频提取、响度和切分', audio), ('中文字幕直显', subtitles),
                  ('图片转换和裁剪', images), ('图片放大', upscale), ('PDF', pdf), ('OCR', ocr), ('语音转文字', speech)]
        for name, check in checks:
            print('开始', name, flush=True)
            try:
                check()
            except (OSError, ValueError, EOFError, KeyError, IndexError, TypeError, ET.ParseError, wave.Error,
                    zipfile.BadZipFile, zlib.error, struct.error) as error:
                failures.append(name)
                print(f'失败 {name}：{error}', flush=True)
                check_station()
            else:
                print('通过', name, flush=True)
        if failures:
            raise ValueError(f'{len(checks)} 组里没过：{"、".join(failures)}。样本留在 {remote}，'
                             f'本次成果 {" ".join(outputs)}')
        for path in outputs:
            pc('rm', path)
        pc('rm', '-r', remote)
    print(f'{len(checks)} 组固定任务全部通过，已清理本次样本和成果。')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--站', dest='station', type=int, choices=(1, 2, 3), required=True)
    parser.add_argument('--版本', dest='version', default='1.6.5')
    parser.add_argument('--pc', default=shutil.which('pc') or '/usr/local/bin/pc')
    try:
        run(parser.parse_args())
    except (OSError, ValueError, StationUnavailable) as error:
        sys.exit(str(error))
