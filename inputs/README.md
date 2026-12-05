# 构建时带进系统盘的程序

- `vm-agent-linux-amd64`、`vm-agent-linux-arm64`：虚拟机里的 1 号进程（本地算力站的一部分，在 envBuilder 里可复现地编译后放到这里）。
- `SHA256SUMS`：上面文件的哈希，构建时核对。

ARM64 构建要求随包提供校验通过的 vm-agent。旧版 x86_64 构建还没有 vm-agent 时，系统盘里就没有它：正式开机会提示「系统盘里没有 vm-agent」并关机；开机核对（`wscompute.test=…`）不受影响。
