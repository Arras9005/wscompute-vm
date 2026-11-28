#!/bin/bash
# 两次构建的系统盘不一样时，找出是哪些文件内容不同（文件清单一样、内容不同时 unsquashfs -lls 看不出来）。
# 以 root 运行（解包要保留属主和扩展属性）。用法：image/repro-diff.sh <第一份 system.img> <第二份 system.img>
set -euo pipefail
a=$(realpath "$1") b=$(realpath "$2")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "== 超级块"
diff <(unsquashfs -s "$a" | grep -v '^Found a valid') <(unsquashfs -s "$b" | grep -v '^Found a valid') || true

for n in 1 2; do
    img=$a; [ $n = 2 ] && img=$b
    unsquashfs -q -n -d "$work/$n" "$img" > /dev/null
    (cd "$work/$n" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum) > "$work/sum-$n.txt"
    (cd "$work/$n" && find . -print0 | LC_ALL=C sort -z | xargs -0 getfattr -h -d -m - --absolute-names 2>/dev/null || true) > "$work/xattr-$n.txt"
done

echo "== 扩展属性"
diff "$work/xattr-1.txt" "$work/xattr-2.txt" | head -40 || true

echo "== 内容不同的文件"
diff "$work/sum-1.txt" "$work/sum-2.txt" | awk '/^</ {print $3}' > "$work/changed.txt" || true
total=$(wc -l < "$work/changed.txt")
echo "共 $total 个"
# 按目录归类，看一眼是哪一类文件
sed 's#^\./##; s#/[^/]*$##' "$work/changed.txt" | LC_ALL=C sort | uniq -c | sort -rn | head -30 || true

echo "== 前 15 个的差异"
head -15 "$work/changed.txt" | while read -r f; do
    bytes=$(cmp -l "$work/1/$f" "$work/2/$f" 2>/dev/null | wc -l || true)
    echo "--- $f（$(stat -c %s "$work/1/$f") 字节，$bytes 个字节不同，$(file -b "$work/1/$f" | cut -c1-60)）"
    case $(file -b --mime-encoding "$work/1/$f") in
        binary) cmp -l "$work/1/$f" "$work/2/$f" 2>/dev/null | head -5 || true ;;
        *) diff -u "$work/1/$f" "$work/2/$f" | head -20 || true ;;
    esac
done
