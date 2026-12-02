# 验收证据索引

本文件将 [验收标准](ACCEPTANCE.md) 的编号映射到实际检查。是否通过以同一提交
的 CI 状态、JSON 报告和日志为准；实现声明不作为通过证据。D04 包发布暂缓执行。

| 编号 | 检查入口与证据 |
| --- | --- |
| M01 | `tests/hadoop_cluster.py` 将 CLI 元数据逐字段与 Hadoop `-stat` 对照 |
| M02 | 真实集群限制每页 3 项，遍历 10 个含中文/空格/百分号的条目，核对完整集合；独立协议测试检查四次续页请求 |
| M03 | `namenode/blocks_test.mbt` 的大整数与异常向量；真实多块/1 GiB 文件位置查询和读取 |
| R01 | 双向客户端交叉验证全部尺寸；`acceptance_resources.py` 使用 Hadoop 写入 1 GiB，再由 MoonHDFS 下载和 SHA-256 核对 |
| R02 | 非对齐、跨块、零长度、EOF、越界和溢出测试；`examples/range_read.sh` 的切片比对 |
| R03 | CRC32/CRC32C 真实文件；独立协议端的损坏、序号、偏移、截断和结束包错误 |
| W01 | 完整写入尺寸矩阵，两种 CRC；Hadoop 读回并逐字节核对；1 GiB SHA-256 对照 |
| W02 | 副本数 1/3 的真实写入；逐块 `fsck` 验证实际副本数，最多等待 60 秒 |
| W03 | 默认冲突拒绝、显式覆盖、续租及 complete；确认丢失代理确保不能报告成功 |
| F01 | 单层/递归 mkdir、幂等、父路径缺失和普通文件冲突 |
| F02 | 文件/非空目录重命名、目标存在时拒绝；Hadoop 读回验证内容 |
| F03 | 文件/目录删除、非空目录拒绝、递归删除和缺失路径结果 |
| E01 | 不存在、权限不足、重复目标、类型冲突、非空目录与无效范围用例 |
| E02 | 独立协议端 2 秒超时/5 秒返回；`cmd/lifecycle` 的读取与写入取消 |
| E03 | `wire`、`ipc`、`namenode`、`datanode` 单元向量与独立协议故障用例 |
| E04 | `tests/fault_proxy.py` 丢弃真实流水线 ACK，以及服务端完成后的 complete 回复；断言失败、无自动重试且不报告成功 |
| E05 | `cmd/lifecycle` 热身后 100 次连接/写入/关闭、重复关闭、取消；检查文件描述符变化 |
| E06 | `resources.json` 记录 release 客户端 1 GiB 上传/下载的峰值 RSS，阈值 256 MiB |
| C01 | 七个 CLI 命令、帮助、配置项、成功与失败退出码；诊断写 stderr |
| C02 | 独立协议端故障及已存在目标测试，核对成功目标与临时文件清理 |
| S01 | `examples/data_processing.sh` 及 `cmd/aggregate`，实际读入、统计、写回和结果断言 |
| S02 | `examples/file_management.sh`，完整文件管理流程与 `cmp` |
| S03 | `examples/range_read.sh`，跨块范围返回与本地切片一致；取消另由生命周期程序检查 |
| D01 | README、公开 API 快照、CLI/示例编译与执行；公开 Git 历史 |
| D02 | Linux/Windows native 和 WasmGC/JS 的 check/build/test；集群、资源与容器任务 |
| D03 | `compose.yaml`、固定镜像摘要、官方分发包 SHA-512、初始化和清理；容器日志及 XML 配置 |
| D04 | 暂缓：未发布 mooncakes.io，也不将本地源码测试称为 registry 消费验证 |
| D05 | `LICENSE`、`NOTICE`、`PROTOCOL.md` 的许可证与来源说明 |
| D06 | Git tag/commit、精确工具链、CI 链接与下述报告、配置、完整日志 |

## 报告位置

- 原生功能任务的 `hadoop-read-validation` 产物：`report.json`、`resources.json`、
  各集群 XML 配置、参考工具/客户端/样例和服务端日志。
- Compose 任务的 `docker-cluster-validation` 产物：容器内同一功能矩阵的报告、
  XML 配置、日志及 `compose.log`。
- 单元/独立协议测试：对应操作系统和目标的 CI 步骤日志。

`report.json` 按块令牌开关分别记录状态与每项检查；`resources.json` 记录实际
提交、文件大小、SHA-256、两次内存测量及生命周期结果。失败会保留失败状态与错误，
必需任务失败或被跳过时不视为工程验证通过。Git tag 必须指向经过这些检查的提交。

测试集群在同机运行三个独立 DataNode，关闭基于瞬时负载的分配筛选，保留权限检查、
实际副本写入和逐块核验。该配置用于可重复的测试，不扩展生产环境或自动恢复承诺。
