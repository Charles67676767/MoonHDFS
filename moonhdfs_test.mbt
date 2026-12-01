///|
test "NameNode protocol identity follows Hadoop ClientProtocol" {
  assert_eq(
    @moonhdfs.namenode_protocol, "org.apache.hadoop.hdfs.protocol.ClientProtocol",
  )
  assert_eq(@moonhdfs.ipc_version, b'\x09')
}
