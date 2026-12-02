# MoonHDFS

[![CI](https://github.com/Charles67676767/MoonHDFS/actions/workflows/ci.yml/badge.svg)](https://github.com/Charles67676767/MoonHDFS/actions/workflows/ci.yml)

**MoonBit 原生 HDFS 客户端与 Hadoop 协议库。**

MoonHDFS 面向需要访问 Hadoop Distributed File System 的 MoonBit 程序，目标是通过
NameNode RPC 和 DataNode 数据传输协议完成文件访问，不要求应用嵌入 Java 客户端或
Rust 存储运行时。

**当前开发版本为 0.1.2。** 已提供原生元数据客户端、完整/范围流式读取、流式写入
和基本文件管理。验证状态以对应提交的 CI 和验收产物为准；目前不应作为生产 HDFS 客户端
使用。协议参考基线为 Apache Hadoop 3.4.2。变更见 [CHANGELOG](CHANGELOG.md)，
版本递增规则见 [版本约定](docs/VERSIONING.md)。

## 首个完整版本的交付范围

完整客户端以 **Linux x86-64 native、Hadoop 3.4.2** 为基线，在现有元数据、分页、
完整/范围读取、1/3 副本写入、CRC32/CRC32C 和文件管理基础上，必须进一步交付：

- Hadoop XML 配置、逻辑集群名称、双 NameNode HA 与有界安全重试。
- 读取副本切换、单节点写入流水线恢复、追加、截断及 `hflush`/`hsync`。
- 异步 Reader/Writer、有界连接池、并发隔离、背压、取消及资源管理。
- 权限、所有者/组、时间和复制因子修改。
- Kerberos 票据缓存/keytab、SASL 认证、完整性和隐私保护。
- 扩展 CLI、完整场景样例、普通/HA/安全/组合集群测试，以及 mooncakes.io 发布。

**上述扩展能力尚待实现和验收，不能从 0.1.2 的绿色 CI 推断其已完成。**
0.1.2 的基础里程碑范围保存于 [历史范围](docs/ACCEPTANCE-0.1.2.md)，其 tag 保持原样。
Windows 原生和 WasmGC/JavaScript 纯协议包按各自验证范围检查，不扩展为完整集群兼容性承诺。

逐项通过条件、测试数据、错误语义、内存限制与发布证据统一见
[首个完整版本验收标准](docs/ACCEPTANCE.md)。以下表格说明当前实现进度。

## 当前能力

| 功能 | 状态 |
| --- | --- |
| Protobuf varint、ZigZag、fixed32/64、字节串及 UTF-8 | 已实现，带消息、字段长度及字段数量限制 |
| Hadoop IPC v9 / Protobuf RPC | SIMPLE 连接上下文、请求、响应及远端异常 |
| 原生 TCP NameNode 客户端 | `stat`、`list_page`、`block_locations`，串行调用、超时及连接关闭 |
| 目录分页与文件元数据 | 必填字段校验、原始字节续页标记、未知字段兼容 |
| DataNode READ_BLOCK | 网络会话、校验协商、包序号/偏移验证、读取完成确认 |
| CRC32 / CRC32C | 增量计算、逐块校验、末尾短块及损坏检测 |
| 文件流式读取与范围读取 | 已实现异步回调背压、跨块读取及范围裁剪；失败关闭连接，不自动重试 |
| CLI | 七个核心命令、帮助、版本和超时/副本/CRC/块配置；下载拒绝覆盖本地文件 |
| 创建写入 | 已实现创建、分块流水线、1/3 副本、确认、续租、完成及显式覆盖 |
| 创建目录、重命名和删除 | 已实现递归选项、精确目标重命名、冲突与缺失结果 |
| 追加、截断、同步、HA、读取/写入恢复、Kerberos / SASL | 最终验收必需，尚未实现 |
| Reader/Writer、连接池及扩展文件管理 | 最终验收必需，尚未实现；现有回调流接口继续保留 |

`wire`、`config`、`ipc`、`namenode`、`checksum`、`datanode` 是可用于 native、
WasmGC 和 JavaScript 的纯协议包；`client`、`cmd/stat` 和 `cmd/moonhdfs` 仅支持 native。
WasmGC/JS 的测试通过不代表能直接在浏览器里连接 HDFS TCP 端口。

## 安装与运行

需要 `moonc >= 1.0.0-rc1`。当前本地和 CI 使用
`1.0.0-rc1+3c0520448`；原生目标还需要 C 编译器，Windows 可使用 Visual Studio
C++ 工具链，Linux 可使用 GCC 或 Clang。JavaScript 目标需要 Node.js。

目前从源码运行，尚未发布到 mooncakes.io：

```sh
git clone https://github.com/Charles67676767/MoonHDFS.git
cd MoonHDFS
moon run cmd/main --target wasm-gc
```

该示例无需集群：解析 HDFS URI、编码 `getFileInfo` 请求、解码固定元数据样本并
验证 `abc` 的 CRC32。预期输出：

```text
NameNode: localhost:8020/a
Encoded getFileInfo frame: 100 bytes
Fixture file: a, length=3
CRC32 verified for fixture data: abc
```

连接使用 SIMPLE 认证的测试 NameNode，查询信息、遍历目录和下载文件：

```sh
moon run cmd/moonhdfs --target native -- --version
moon run cmd/moonhdfs --target native -- stat hdfs://localhost:8020/data/example.txt hdfs
moon run cmd/moonhdfs --target native -- ls hdfs://localhost:8020/data hdfs
moon run cmd/moonhdfs --target native -- get hdfs://localhost:8020/data/example.txt hdfs example.txt
moon run cmd/moonhdfs --target native -- get hdfs://localhost:8020/data/example.txt hdfs slice.bin 513 1024
moon run cmd/moonhdfs --target native -- mkdir hdfs://localhost:8020/data/new hdfs --parents
moon run cmd/moonhdfs --target native -- put hdfs://localhost:8020/data/new/input hdfs local.txt --replication 3 --checksum CRC32C
moon run cmd/moonhdfs --target native -- mv hdfs://localhost:8020/data/new/input hdfs /data/new/renamed
moon run cmd/moonhdfs --target native -- rm hdfs://localhost:8020/data/new hdfs --recursive
```

将地址、端口、路径和有效用户名替换为测试集群的实际配置。该命令直接连接
NameNode RPC 端口，不是 WebHDFS HTTP 接口；SIMPLE 用户名不提供密码认证。
最后一条命令读取 offset=513、length=1024 的范围，超过文件末尾时返回剩余内容。
`get` 的目标文件必须不存在；传输失败尝试清理本次临时文件，成功后才重命名为目标。
原有 `cmd/stat` 示例继续保留。

通用连接超时可用 `--timeout-ms 2000` 配置。写入默认拒绝覆盖，只有显式
`--overwrite` 才替换现有文件。写入异常可能发生在服务端已接受部分数据或完成
之后，应查询目标状态再决定清理或重新发起操作；客户端不自动重试有副作用的操作。
三个可运行的完整工作流见 [examples](examples/README.md)。

## 库使用示例

原生包的 `moon.pkg` 导入：

```moonbit
import {
  "charles67676767/moonhdfs/client",
}
```

在原生异步入口内读取元数据和一页目录内容：

```moonbit
async fn main {
  let client = @client.Client::connect("hdfs://localhost:8020/", "hdfs")
  defer client.close()
  match client.stat("/data/example.txt") {
    Some(status) => println("length=\{status.length}, owner=\{status.owner}")
    None => println("not found")
  }
  match client.list_page("/data") {
    Some(page) => {
      for entry in page.entries {
        println(entry.name_string())
      }
      println("remaining=\{page.remaining}")
    }
    None => println("directory not found")
  }
  let count = client.read(
    "/data/example.txt",
    bytes => println("verified chunk: \{bytes.length()} bytes"),
    offset=513UL,
    length=Some(1024UL),
  )
  println("received=\{count}")
}
```

继续分页时，将返回的 `next_start_after` 原样传给下一次 `list_page` 的
`start_after` 参数，直到 `remaining` 为零。同一连接不允许重叠调用；RPC、网络或
超时错误会关闭连接，需要重新连接。`read` 仅把已验证的数据交给异步回调，等待
回调完成后继续读取；回调失败或读取错误会关闭客户端。它目前仅支持已关闭的普通
副本文件，不读取构建中、加密或纠删码文件，不自动切换副本重试。所有公开 API 可在各包的
`pkg.generated.mbti` 中查看。

写入 API 的输入是异步数据源，返回非空 `Bytes` 继续，返回 `None` 结束；每次输入
最多 8 MiB。成功返回表示已收到流水线确认并完成 NameNode 的 complete：

```moonbit
let mut sent = false
let count = client.write("/data/new.txt", () => {
  if sent { None } else { sent = true; Some(b"MoonHDFS\n") }
}, replication=3U)
println("written=\{count}")
```

该片段使用已有的异步入口和客户端；目标父目录需存在。关闭客户端会关闭活动数据及
续租连接，并中断等待中的写入；取消异步任务也会回收其后台续租任务。

## 验证

```sh
moon check --target native --deny-warn
moon build --target native --deny-warn
moon test --target native --deny-warn
moon test --target wasm-gc --deny-warn
moon test --target js --deny-warn
moon fmt --check
moon info
python tests/reference_server.py
python tests/reference_read.py
```

MoonBit 测试覆盖黄金字节向量、截断与溢出、资源限制、分片帧、元数据分页、
RPC 错误、CRC 损坏和 TCP 生命周期。Python 3 标准库测试独立构造协议响应并
检查 CLI 发出的连接上下文与请求，覆盖成功、路径不存在、远端异常、跨块/范围
读取、错乱包、校验损坏和临时文件清理。独立协议测试只使用本机回环端口。
GitHub Actions 在 Linux 检查三个目标，在 Windows 检查原生目标，并运行独立 TCP 测试。

Linux 真实集群测试使用官方 Hadoop 3.4.2 分发包（CI 先验证固定 SHA-512），启动
一个 NameNode 和三个 DataNode，覆盖 CRC32/CRC32C、块访问令牌开关、跨块/范围
读取、分页和权限错误，保存报告与日志。已安装该版本 Hadoop 和 Java 11 的 Linux
环境可以复现：

```sh
export HADOOP_HOME=/path/to/hadoop-3.4.2
export JAVA_HOME=/path/to/jdk-11
moon build --target native --deny-warn
python tests/hadoop_cluster.py
```

脚本只启动和停止自身测试进程，状态位于 `_build/hadoop-validation/`。尚未验证的
完整验证结果由 CI 的 `report.json`、`resources.json` 和容器日志确认；包发布仍暂缓，当前尚未完成
[最终验收](docs/ACCEPTANCE.md)。协议范围、参考来源与现有限制见
[协议说明](docs/PROTOCOL.md)，开发顺序见 [路线图](docs/ROADMAP.md)。

## Docker Compose 复现

需要 Docker Engine 和 Docker Compose。先从 Apache 官方站点下载 Hadoop 3.4.2：

```sh
python docker/prepare.py
docker compose up --build --abort-on-container-exit --exit-code-from verify
docker compose down -v
```

构建会验证分发包 SHA-512；Java 11 基础镜像以内容摘要固定。测试在一个隔离容器
内启动一个 NameNode 和三个独立 DataNode 进程，不发布宿主端口。源码只读挂载，
构建和集群数据存放在命名卷；`down -v` 清理本项目测试容器及命名卷。
Native Linux CI 另外运行 `python tests/acceptance_resources.py`，测量 release 构建
1 GiB 上传/下载内存，并验证生命周期、取消和续租；Docker 任务复现功能与故障矩阵。

逐项检查与产物位置见 [验收证据索引](docs/VALIDATION.md)。准备脚本优先使用 Apache
CDN，失败后尝试归档站，并在替换本地归档前校验内容。下载文件和所有生成产物均不入库。

## 许可证与参考

采用 [Apache-2.0](LICENSE) 许可证。本项目独立实现 Hadoop 客户端协议，参考
[Apache Hadoop 3.4.2](https://github.com/apache/hadoop/tree/rel/release-3.4.2)
的协议定义，不是 Apache Software Foundation 项目。来源与声明见
[NOTICE](NOTICE) 和 [协议说明](docs/PROTOCOL.md)。
