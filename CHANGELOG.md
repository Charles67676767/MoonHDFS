# Changelog

## 0.1.2

- 实现流式创建写入、1/3 副本流水线、CRC32/CRC32C、包确认、独立连接续租及完成确认。
- 增加目录创建、精确目标重命名、显式递归删除及对应 CLI；增加超时、副本、校验和块大小选项。
- 提供三个完整工作流：数据处理后写回、文件管理和跨块范围读取。
- 增加逐字段元数据对照、写入确认丢失代理、1 GiB 内存测量、100 次连接/写入释放、取消及续租验证。
- 增加固定基础镜像和 Hadoop 校验值的 Docker Compose 复现，以及相应 CI。
- CRC 计算改为查表，保留已知向量与增量验证。

验证记录以对应提交的 CI 和验收产物为准。mooncakes.io 包发布仍暂缓。

## 0.1.1

- 增加 `getBlockLocations` 请求与块、DataNode 地址、块访问令牌解析，保留 64 位精度。
- 增加 DataNode 读取会话、CRC32/CRC32C 协商、包序号与偏移验证，以及读取完成确认。
- 增加 `Client::read` 异步流式接口，支持跨块、范围裁剪、背压和失败关闭。
- 增加统一原生 CLI 的 `stat`、`ls`、`get`、帮助和版本查询；下载先写临时文件，
  成功后再置为目标，拒绝覆盖已有本地文件。
- 增加独立 NameNode/DataNode 测试端，覆盖范围、空文件、分页、损坏与失败清理。
- 增加 Hadoop 3.4.2 单 NameNode、三 DataNode 读取互操作脚本和 CI 任务，分别验证
  块访问令牌开关、CRC32/CRC32C、真实跨块读取及权限错误。

该版本仍为 pre-alpha。HDFS 写入、文件管理修改操作、完整资源验收及 mooncakes.io
发布仍待完成；完整验收范围见 [ACCEPTANCE.md](docs/ACCEPTANCE.md)。

## 0.1.0

- 初始化有界 Protobuf、Hadoop IPC、元数据与目录分页、CRC32/CRC32C、READ_BLOCK 协议组件。
- 提供原生 TCP 元数据客户端、离线示例、回环测试、多目标 CI、协议来源及许可证。
