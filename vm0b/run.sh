#!/bin/bash
# Linux x86_64 下以 dev 运行。调用者分别记录三个命令的用时、退出码和输出。
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
case ${1:-} in
    node)
        export PATH="$root/tools/node/bin:$PATH"
        cd "$root/examples/node"
        npm ci --offline --cache "$root/cache/npm" --ignore-scripts --no-audit --no-fund
        npm test
        ;;
    java)
        export JAVA_HOME="$root/tools/jdk"
        cd "$root/examples/java"
        "$root/tools/maven/bin/mvn" -B -ntp -o "-Dmaven.repo.local=$root/cache/maven" clean test
        ;;
    python)
        cd "$root/examples/python"
        python3 -m venv --clear .venv
        .venv/bin/python -m pip --isolated --disable-pip-version-check install --no-index --no-cache-dir \
            --find-links "$root/cache/wheels" --require-hashes -r requirements.txt
        .venv/bin/python -m pytest -q
        ;;
    *)
        echo "用法：bash vm0b/run.sh node|java|python" >&2
        exit 2
        ;;
esac
