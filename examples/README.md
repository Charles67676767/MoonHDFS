# 三个完整样例

从仓库根目录运行，需要 MoonBit、原生编译器、Bash、Python 3 和一个允许 SIMPLE
用户读写的 Hadoop 3.4.2 测试集群。传入 NameNode RPC URI 和有效用户名：

```sh
bash examples/data_processing.sh hdfs://localhost:8020 hdfs
bash examples/file_management.sh hdfs://localhost:8020 hdfs
bash examples/range_read.sh hdfs://localhost:8020 hdfs
```

- 数据处理：上传两份文本，通过 MoonBit 库分页遍历、流式统计换行数与字节数，再
  将结果写回 HDFS、下载并比对，最后删除本次测试数据。
- 文件管理：创建目录、上传、查询、列目录、下载比对、重命名、删除。
- 范围读取：生成跨块二进制文件，上传后读取一个横跨 8 MiB 块边界的非对齐区间，
  将返回字节与本地切片逐字节比较。

脚本为每次运行分配独立的 HDFS 路径；正常完成后清理该路径。异常退出时保留远端
路径供定位，终端日志显示该路径，可在检查后显式删除。临时本地文件由退出钩子清理。
它们调用同一个 MoonBit 客户端，应用侧不使用 Java HDFS 客户端。

无现成集群时，准备官方分发包后可通过根目录 `compose.yaml` 在容器内执行真实
三节点集群验证；具体准备与清理步骤见主 README。集群验证也检查三个场景及其结果。
