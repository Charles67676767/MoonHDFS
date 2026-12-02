# 测试与复现

测试分为 MoonBit 单元测试、独立协议端、真实 Hadoop 集群、故障注入和资源测量。
对应提交的 CI 日志及 JSON 报告记录实际结果；计划中的功能不计入当前测试覆盖。

## 工具链与目标

当前使用 `moonc 1.0.0-rc1+3c0520448`。原生目标需要 C 编译器；JavaScript 目标需要
Node.js。Linux native 覆盖完整集群流程，Windows native 覆盖单元和 TCP 回环；纯协议
包同时覆盖 native、WasmGC 和 JavaScript。浏览器不能直接使用原生 TCP 客户端。

```sh
moon check --target native --deny-warn
moon build --target native --deny-warn
moon test --target native --deny-warn
moon fmt --check
moon info
git diff --exit-code -- '*.mbti'
python tests/reference_server.py
python tests/reference_read.py
```

协议目标可将上述 MoonBit 命令的 `native` 替换为 `wasm-gc` 或 `js`。Python 协议端
独立构造 IPC 和数据包，检查请求字段、分片、分页、范围、CRC、错误与超时。

## Hadoop 互操作

需要 Linux、Java 11 和 Hadoop 3.4.2，设置 `JAVA_HOME`、`HADOOP_HOME` 后运行：

```sh
moon build --target native --deny-warn
python tests/hadoop_cluster.py
```

脚本启动一个 NameNode 和三个独立 DataNode，仅管理自身测试进程。固定 8 MiB 块、
512 字节校验块、每页 3 条和权限检查，分别启用/关闭块令牌；覆盖两种 CRC、1/3
副本、空文件、校验块和数据块边界、UTF-8/二进制内容、跨块与范围操作。

文件由 Hadoop 写入后通过 MoonHDFS 下载，另由 MoonHDFS 写入后使用 Hadoop 读回。
元数据逐字段比较；写入块健康及实际副本数由 `fsck` 检查。三个 Shell 示例也在集群
上执行并比较结果，具体用法见 [examples](../examples/README.md)。

`tests/fault_proxy.py` 在真实服务端处理后丢弃数据确认或 complete 回复，检查失败、
未确认结果及无盲目重试；独立协议端另覆盖包损坏、断连、超时和本地下载清理。

## 资源与生命周期

```sh
python tests/resource_usage.py
```

该脚本使用 release 客户端执行 1 GiB 上传/下载，通过 Hadoop 客户端交叉读取和 SHA-256
比较，并由 `/usr/bin/time` 分别记录客户端峰值 RSS。当前测试上限为 256 MiB，
不包含独立 Hadoop 服务进程。`cmd/lifecycle` 检查 100 次连接/写入后的文件描述符、
重复关闭、读取/写入取消及长时间写入；峰值内存和生命周期输出保存在报告中。

## Docker Compose

```sh
python docker/prepare.py
docker compose up --build --abort-on-container-exit --exit-code-from verify
docker compose down -v
```

准备脚本验证官方 Hadoop 分发包的 SHA-512，Dockerfile 固定 Java 基础镜像摘要。
容器复现集群功能和故障测试；大文件资源测量在独立 Linux CI 步骤运行。

## 日志与报告

- 原生 CI 的 `hadoop-read-validation`：`report.json`、`resources.json`、XML 配置及日志。
- 容器 CI 的 `docker-cluster-validation`：功能报告、XML 配置、集群日志及 `compose.log`。
- 本地输出位于 `_build/hadoop-validation/`；生成文件不纳入 Git。

`report.json` 分块令牌开关记录状态和用例；`resources.json` 记录文件大小、摘要、
内存及生命周期输出。需要同时查看运行的源码提交和具体步骤，不能从报告文件存在
或某个 CI 任务成功推断尚未实现的能力已经受到覆盖。

## 已知覆盖不足

- 目录多页结果已有测试，仍需补充空目录返回空页的专门断言。
- 长时间写入测试尚未直接断言服务端收到续租及完成/取消后停止，也需独立观察后台任务结束。
- 当前原生报告含提交号，容器报告尚需直接传入源码提交号。
- HA、读取副本切换、写入恢复、追加/截断/同步、连接池及 Kerberos/SASL 尚未实现；
  现有测试结果不能用于这些能力。开发顺序见 [ROADMAP.md](ROADMAP.md)。
