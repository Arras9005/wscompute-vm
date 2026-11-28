# 第 0b 阶段的离线样例

`vm0b-v1-offline.zip` 用于 Linux x86_64。外层压缩包包含 `vm0b.tar.gz` 和它的 SHA-256。在 Windows 上解开 ZIP 后，将 tar.gz 原样传入虚拟机，在 dev 用户的可写目录执行下列命令。

```sh
tar -xzf vm0b.tar.gz
bash vm0b/run.sh node
bash vm0b/run.sh java
bash vm0b/run.sh python
```

每条命令都使用包内的项目和依赖，分别运行 Jest、JUnit、pytest，以退出码报告成败。Python 使用系统盘的 `python3` 和 `venv`，另外两项使用包内的 Node、Temurin JDK 和 Maven。工具的上游下载地址、版本和哈希在 `toolchains` 中，发布包内的 `vm0b/BUILDINFO.txt` 也记录这些信息。

GitHub Actions 先联网下载依赖，然后在禁网的 Debian 容器里以普通用户解包、运行三条命令。标签 `vm0b-v<序号>` 通过测试后会发布离线 ZIP、校验文件和与包内 JDK 配套的上游源码。
