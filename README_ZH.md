# MoonMDF4

[English](README.md) · [可执行示例](README.mbt.md) · [格式边界](docs/conformance.md) · [设计](docs/design.md) · [基准](docs/benchmarks.md)

想在浏览器里查看一段电池包电压，不必先把整份路试日志搬进内存。MoonMDF4 解析
**ASAM MDF 4.10 / 4.20 行式测量数据子集**，保留原始值、物理值和无效标记，也能写出
MDF 4.10 数值通道。核心用纯 MoonBit 和标准 core 包实现，可接收字节或调用方提供的
区间读取函数，不绑定自定义 C/JS FFI，不依赖外部 zlib 或 Python，不发网络请求。

**非目标（Non-Goals）**：不支持 MDF 2/3；不执行 Type 3 自由代数公式；不做 CAN/LIN
DBC 解包、加密附件解密和波形 GUI。不是完整标准合规验证器，未经 ASAM 认证。
4.20 列式存储和远程主通道不在本版范围内。

| 组件 | Native | Wasm-GC | JS |
|---|---:|---:|---:|
| 读取、换算、解压、区间规划、写出 | 370/370 | 370/370 | 370/370 |
| `mdf4-inspect` 文件命令行 | 支持 | 不支持 | 不支持 |
| Python 差分 | 离线调用 Native CLI | — | — |

三端复跑同一套测试，不能相加当作独立用例；每端含 3 个 Markdown 示例。
`xujinyang/moonmdf4` 为本地源码包，尚未发布到 registry。

## 本地试用

实测 `moon 0.1.20261207`、GCC、固定安装在 `~/.local/bin/node` 的 Node 22。在仓库根执行：

```sh
export PATH="$HOME/.local/bin:$HOME/.moon/bin:$PATH"
scripts/build-cli.sh
cli=_build/bin/mdf4-inspect
mkdir -p .oracle
file=.oracle/demo.mf4
"$cli" write-demo "$file" 12 transpose
"$cli" inspect "$file"
"$cli" validate "$file"
"$cli" dump-channel "$file" sensor_0_1 --format json
"$cli" range-plan "$file" sensor_0_1 --start 2 --count 3
"$cli" dump-window "$file" sensor_0_1 --start 2 --count 3
```

`write-demo OUT` 默认种子 0 和 `dt`，会覆盖指定输出；可追加 `SEED dt|dz|transpose`。
`dump-channel` 支持 `json`（默认）和 `csv`，`read-all` 为差分提供机器可读结果。
`inspect` 和窗口命令按页读元数据，其余全量解码命令限制本地文件为 128 MiB。
解析失败输出包含块类型、偏移与原因的 JSON `MdfError`，退出 1；参数或文件系统错误退出 2。

## 用库读取

小文件直接 `@moonmdf4.parse(bytes)`。对可定位的大文件，`read` 按 `Int64` 偏移、
`Int` 长度返回等长字节；调用方可异步获取区间，按原请求顺序交给 `decode`：

```moonbit
let meta = @moonmdf4.index(file_size, read)
let plan = meta.plan("pack_voltage", start=1200, count=64)
let parts = plan.ranges().map(part => read(part.offset, part.length))
let samples = plan.decode(parts)
```

排序定长记录的 DT 只取字段及无效位所在字节；DZ 要取命中的完整压缩成员。`time_plan`
在单调时间主通道上二分定位左闭右开时间窗。交错记录、SD 变长通道使用全量解码，
不会误报可精确随机访问。详见[可执行示例](README.mbt.md)和[限额](docs/design.md)。

写出器支持多组时间轴、大小端数值、线性和查表 CC，包含 FH、SI。DZ 写出采用 **zlib
封装的 DEFLATE 存储块**，不承诺体积变小；读取另支持固定和动态 Huffman 树。

## 验证与数据口径

```sh
scripts/verify.sh
moon bench --target native --release
python3 scripts/loc.py
python3 scripts/check_package.py
../.venv-oracles/bin/python scripts/diff_oracle.py
```

- `asammdf==8.8.35` 仅用于独立离线验证。脚本本地退出 **0**：读 92 文件、2,132 通道、
  115,207 样本；写 24 文件、288 通道、8,640 样本回读；71 个畸形文件均返回结构化错误；
  84 个稀疏窗口与全量结果一致。双向观察到的最大绝对数值误差均为 0，无跳过或吞错。
  数据为合成文件，不代表真实车厂日志或官方认证语料。
- Native release：DT 解析 **176.50 MB/s**，动态 DZ 解压加逆转置 **230.82 MB/s**，
  线性换算 **8,643 万次/秒**。仅指指定内存负载，见[基准方法](docs/benchmarks.md)。
- 已跟踪 `.mbt` 物理行：**核心 2,363**、原生 CLI 286、测试 2,261（含生成向量 1,882）、
  基准 42；Python 和 Markdown 示例不混入核心。`scripts/loc.py` 可复算。
- `scripts/check_package.py` 核对 `moon package --list`、ZIP 实际条目、CRC 和逐字节内容。
  包内不含差分脚本、测试语料、样本、日志和构建产物。CI 已配置，以上为 WSL2 本地实测。

许可证 [Apache-2.0](LICENSE)。另见[参考与授权边界](THIRD_PARTY_NOTICES.md)、
[版本记录](CHANGELOG.md)。贡献时请附可复现的最小测试，不要提交保密测量数据。
