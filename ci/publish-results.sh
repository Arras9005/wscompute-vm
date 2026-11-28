#!/bin/bash
# 把这次运行的日志推到 ci-results 分支，开发机用 git fetch 取（这台服务器上没有 GitHub 的命令行工具）。
# 公开仓库：日志里只有构建输出，没有秘密。用法：ci/publish-results.sh <名字> <日志目录>
set -euo pipefail
name=$1 src=$(realpath "$2")
dest="$name/${GITHUB_RUN_NUMBER}-${GITHUB_SHA:0:7}"
url="https://x-access-token:${GITHUB_TOKEN}@github.com/${GITHUB_REPOSITORY}.git"
tmp=$(mktemp -d)
if git clone -q --depth 1 --branch ci-results "$url" "$tmp/r" 2>/dev/null; then :; else
    git init -q "$tmp/r"
    git -C "$tmp/r" checkout -q --orphan ci-results
    git -C "$tmp/r" remote add origin "$url"
fi
cd "$tmp/r"
mkdir -p "$dest"
cp -r "$src"/. "$dest/"
{ echo "$dest"; echo "ref=$GITHUB_REF sha=$GITHUB_SHA run=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"; } > "$name/LATEST"
git add -A
git -c user.name=github-actions -c user.email=41898282+github-actions[bot]@users.noreply.github.com \
    commit -q -m "$name #$GITHUB_RUN_NUMBER ${GITHUB_SHA:0:7}"
for _ in 1 2 3 4 5; do
    git push -q origin HEAD:ci-results && exit 0
    git pull -q --rebase origin ci-results || true
    sleep 3
done
exit 1
